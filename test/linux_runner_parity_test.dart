// Gene - Dec, 26, 2026: static source and CMake parity checks for Linux GTK3 runner plugin

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Directory _findRepoRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync() &&
        Directory(p.join(dir.path, 'linux', 'runner')).existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      return Directory.current;
    }
    dir = parent;
  }
}

// Strips // and /* */ comments while keeping string, char, and C++ raw string literals intact.
String _stripCppComments(String source) {
  final out = StringBuffer();
  var inString = false;
  var inChar = false;
  var escaped = false;
  var i = 0;

  while (i < source.length) {
    final c = source[i];
    final next = i + 1 < source.length ? source[i + 1] : '';

    if (inString || inChar) {
      out.write(c);
      if (escaped) {
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if ((inString && c == '"') || (inChar && c == "'")) {
        inString = false;
        inChar = false;
      }
      i++;
      continue;
    }

    // Handle C++11 raw string literals like R"CSS(...)CSS".
    if (c == 'R' && next == '"') {
      final openParen = source.indexOf('(', i + 2);
      if (openParen != -1) {
        final delim = source.substring(i + 2, openParen);
        final closeMarker = ')$delim"';
        final closeIndex = source.indexOf(closeMarker, openParen + 1);
        if (closeIndex != -1) {
          final end = closeIndex + closeMarker.length;
          out.write(source.substring(i, end));
          i = end;
          continue;
        }
      }
    }

    if (c == '/' && next == '/') {
      while (i < source.length && source[i] != '\n') {
        i++;
      }
      continue;
    }

    if (c == '/' && next == '*') {
      i += 2;
      while (i + 1 < source.length &&
          !(source[i] == '*' && source[i + 1] == '/')) {
        if (source[i] == '\n') {
          out.write('\n');
        }
        i++;
      }
      i += 2;
      continue;
    }

    if (c == '"') {
      inString = true;
    } else if (c == "'") {
      inChar = true;
    }
    out.write(c);
    i++;
  }

  return out.toString();
}

// Strips CMake # line comments outside double-quoted strings.
String _stripCmakeComments(String source) {
  final out = StringBuffer();
  var inQuotes = false;
  var escaped = false;
  var i = 0;

  while (i < source.length) {
    final c = source[i];
    if (inQuotes) {
      out.write(c);
      if (escaped) {
        escaped = false;
      } else if (c == r'\') {
        escaped = true;
      } else if (c == '"') {
        inQuotes = false;
      }
      i++;
      continue;
    }

    if (c == '#') {
      while (i < source.length && source[i] != '\n') {
        i++;
      }
      continue;
    }

    if (c == '"') {
      inQuotes = true;
    }
    out.write(c);
    i++;
  }

  return out.toString();
}

String _readActiveLinuxFile(
  List<String> relativeParts, {
  bool isCmake = false,
}) {
  final root = _findRepoRoot();
  final file = File(p.joinAll(<String>[root.path, ...relativeParts]));
  expect(file.existsSync(), isTrue, reason: 'Missing ${file.path}');
  final raw = file.readAsStringSync();
  return isCmake ? _stripCmakeComments(raw) : _stripCppComments(raw);
}

String _extractFunctionBody(String source, String signaturePrefix) {
  final start = source.indexOf(signaturePrefix);
  expect(start, isNonNegative, reason: 'Missing function: $signaturePrefix');
  final openBrace = source.indexOf('{', start);
  expect(
    openBrace,
    isNonNegative,
    reason: 'Missing body brace for $signaturePrefix',
  );

  var depth = 0;
  for (var i = openBrace; i < source.length; i++) {
    final c = source[i];
    if (c == '{') {
      depth++;
    } else if (c == '}') {
      depth--;
      if (depth == 0) {
        return source.substring(openBrace, i + 1);
      }
    }
  }
  fail('Unclosed brace for $signaturePrefix');
}

void main() {
  group('Linux CMake runner & dependency invariants', () {
    test(
      'runner CMakeLists registers all Linux plugin sources, C++17, and pthread',
      () {
        final cmake = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'CMakeLists.txt',
        ], isCmake: true);

        final execMatch = RegExp(
          r'add_executable\s*\(([\s\S]*?)\)',
        ).firstMatch(cmake);
        expect(
          execMatch,
          isNotNull,
          reason: 'Missing active add_executable block',
        );
        final execBlock = execMatch!.group(1)!;

        for (final fileName in const <String>[
          'main.cc',
          'my_application.cc',
          'linux_capture_plugin.cc',
          'linux_pin_window.cc',
          'linux_quick_access_overlay.cc',
          'linux_video_player.cc',
        ]) {
          expect(
            execBlock,
            contains('"$fileName"'),
            reason: '$fileName must be listed in active add_executable',
          );
        }

        expect(
          RegExp(
            r'target_compile_features\s*\([^)]*cxx_std_17',
          ).hasMatch(cmake),
          isTrue,
          reason: 'Runner target must enable cxx_std_17',
        );
        expect(
          RegExp(r'target_link_libraries\s*\([^)]*pthread').hasMatch(cmake),
          isTrue,
          reason: 'Runner target must link pthread',
        );
      },
    );

    test('top-level linux CMakeLists adds zero extra pkg_check_modules', () {
      final cmake = _readActiveLinuxFile(const <String>[
        'linux',
        'CMakeLists.txt',
      ], isCmake: true);

      final matches = RegExp(
        r'pkg_check_modules\s*\(([\s\S]*?)\)',
      ).allMatches(cmake).toList();

      expect(
        matches.length,
        2,
        reason: 'Expected only gtk+-3.0 and keybinder-3.0 in pkg_check_modules',
      );

      final modules = matches.map((m) => m.group(1)!).toList();
      expect(modules[0], contains('gtk+-3.0'));
      expect(modules[1], contains('keybinder-3.0'));
    });
  });

  group('Linux my_application lifecycle invariants', () {
    test(
      'includes linux_capture_plugin.h, registers after plugins, and disposes on shutdown/dispose',
      () {
        final src = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'my_application.cc',
        ]);

        expect(src, contains('#include "linux_capture_plugin.h"'));

        final activateBody = _extractFunctionBody(
          src,
          'static void my_application_activate(',
        );
        final regPluginsIdx = activateBody.indexOf('fl_register_plugins(');
        final captureRegIdx = activateBody.indexOf(
          'LinuxCapturePluginRegister(',
        );
        expect(regPluginsIdx, isNonNegative);
        expect(captureRegIdx, greaterThan(regPluginsIdx));

        final shutdownBody = _extractFunctionBody(
          src,
          'static void my_application_shutdown(',
        );
        expect(shutdownBody, contains('LinuxCapturePluginDispose('));

        final disposeBody = _extractFunctionBody(
          src,
          'static void my_application_dispose(',
        );
        expect(disposeBody, contains('LinuxCapturePluginDispose('));
      },
    );
  });

  group('Linux capture MethodChannel plugin invariants', () {
    test(
      'registers snipsnap/capture with FlStandardMethodCodec and emits expected callbacks',
      () {
        final src = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'linux_capture_plugin.cc',
        ]);

        final registerBody = _extractFunctionBody(
          src,
          'void LinuxCapturePluginRegister(',
        );
        expect(registerBody, contains('fl_standard_method_codec_new('));
        expect(registerBody, contains('fl_method_channel_new('));
        expect(registerBody, contains('"snipsnap/capture"'));
        expect(
          registerBody,
          contains('fl_method_channel_set_method_call_handler('),
        );

        for (final callbackName in const <String>[
          'onQuickAccessAction',
          'onVideoPlayerProgress',
          'onVideoPlayerCompleted',
        ]) {
          expect(
            src,
            contains('"$callbackName"'),
            reason: 'Plugin must emit $callbackName',
          );
        }
      },
    );

    test(
      'handles all live CaptureService methods and quick-access card aliases',
      () {
        final pluginSrc = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'linux_capture_plugin.cc',
        ]);
        final dartSrc = _readActiveLinuxFile(const <String>[
          'lib',
          'services',
          'capture_service.dart',
        ]);

        const liveMethods = <String>[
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
        ];

        for (final method in liveMethods) {
          expect(
            pluginSrc,
            contains('"$method"'),
            reason: 'linux_capture_plugin.cc must handle "$method"',
          );
          expect(
            dartSrc,
            contains("'$method'"),
            reason: 'CaptureService must invoke "$method"',
          );
        }

        for (final alias in const <String>[
          'showQuickAccessCard',
          'dismissQuickAccessCard',
          'dismissAllQuickAccessCards',
          'showQuickAccessToast',
        ]) {
          expect(
            pluginSrc,
            contains('"$alias"'),
            reason: 'linux_capture_plugin.cc must keep alias "$alias"',
          );
        }
      },
    );

    test(
      'LinuxCapturePluginDispose clears channel handler and tears down all 3 managers, and OnMainWindowDestroy disposes before FlTextureRegistrar teardown',
      () {
        final src = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'linux_capture_plugin.cc',
        ]);

        final disposeBody = _extractFunctionBody(
          src,
          'void LinuxCapturePluginDispose()',
        );
        expect(disposeBody, contains('video_player_manager->DisposeAll()'));
        expect(disposeBody, contains('video_player_manager.reset()'));
        expect(
          disposeBody,
          contains('quick_access_manager->DismissAll(false)'),
        );
        expect(disposeBody, contains('quick_access_manager.reset()'));
        expect(disposeBody, contains('pin_manager.reset()'));
        expect(
          RegExp(
            r'fl_method_channel_set_method_call_handler\s*\([^,]+,\s*nullptr\s*,\s*nullptr\s*,\s*nullptr\s*\)',
          ).hasMatch(disposeBody),
          isTrue,
          reason: 'Must clear method call handler during dispose',
        );
        expect(disposeBody, contains('g_clear_object(&g_plugin->channel)'));

        final destroyBody = _extractFunctionBody(
          src,
          'void OnMainWindowDestroy(',
        );
        expect(
          destroyBody,
          contains('LinuxCapturePluginDispose()'),
          reason:
              'OnMainWindowDestroy must dispose plugin before FlView tears down FlTextureRegistrar',
        );
      },
    );
  });

  group('Linux pin window & quick-access overlay invariants', () {
    test(
      'linux_pin_window sets frameless always-on-top flags, move drag, and unrefs pixbuf',
      () {
        final src = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'linux_pin_window.cc',
        ]);

        expect(src, contains('gtk_window_set_decorated('));
        expect(src, contains('gtk_window_set_keep_above('));
        expect(src, contains('gtk_window_set_skip_taskbar_hint('));
        expect(src, contains('gtk_window_begin_move_drag('));
        expect(src, contains('g_object_unref('));
        expect(src, contains('pin->pixbuf'));
      },
    );

    test(
      'linux_quick_access_overlay stays non-activating, supports URI drag, and removes timers',
      () {
        final src = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'linux_quick_access_overlay.cc',
        ]);

        expect(
          RegExp(
            r'gtk_window_set_accept_focus\s*\([^,]+,\s*FALSE\s*\)',
          ).hasMatch(src),
          isTrue,
          reason: 'Quick-access overlay must not steal window focus',
        );
        expect(src, contains('GDK_WINDOW_TYPE_HINT_NOTIFICATION'));
        expect(src, contains('gtk_drag_source_set('));
        expect(src, contains('"text/uri-list"'));
        expect(src, contains('g_filename_to_uri('));
        expect(src, contains('g_source_remove('));
      },
    );
  });

  group('Linux video player invariants', () {
    test(
      'uses FlPixelBufferTexture, safe fork/execvp without system/popen, g_idle_add, and kill+waitpid',
      () {
        final src = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'linux_video_player.cc',
        ]);

        // Gene - Dec, 30, 2026: FlPixelBufferTexture exposes fl_pixel_buffer_texture_get_type() rather than FL_TYPE_PIXEL_BUFFER_TEXTURE
        // expect(src, contains('FL_TYPE_PIXEL_BUFFER_TEXTURE'));
        expect(src, contains('fl_pixel_buffer_texture_get_type()'));
        expect(src, contains('fl_texture_registrar_register_texture('));
        expect(
          src,
          contains('fl_texture_registrar_mark_texture_frame_available('),
        );
        expect(src, contains('fl_texture_registrar_unregister_texture('));

        expect(src, contains('fork('));
        expect(src, contains('execvp('));
        expect(
          RegExp(r'\bsystem\s*\(').hasMatch(src),
          isFalse,
          reason: 'Must never call system() when launching ffmpeg/ffprobe',
        );
        expect(
          RegExp(r'\bpopen\s*\(').hasMatch(src),
          isFalse,
          reason: 'Must never call popen() when launching ffmpeg/ffprobe',
        );

        expect(src, contains('g_idle_add('));
        expect(src, contains('kill('));
        expect(src, contains('waitpid('));
      },
    );

    test(
      'retains FlTextureRegistrar via g_object_ref and releases after DisposeAll',
      () {
        final src = _readActiveLinuxFile(const <String>[
          'linux',
          'runner',
          'linux_video_player.cc',
        ]);

        final ctorBody = _extractFunctionBody(
          src,
          'LinuxVideoPlayerManager::LinuxVideoPlayerManager(',
        );
        expect(ctorBody, contains('g_object_ref(registrar_)'));

        final dtorBody = _extractFunctionBody(
          src,
          'LinuxVideoPlayerManager::~LinuxVideoPlayerManager()',
        );
        final disposeAllIdx = dtorBody.indexOf('DisposeAll();');
        final clearObjIdx = dtorBody.indexOf('g_clear_object(&registrar_);');
        expect(disposeAllIdx, isNonNegative);
        expect(clearObjIdx, greaterThan(disposeAllIdx));
      },
    );
  });
}
