// Gene - Nov, 08, 2026: Native Windows C++ implementation for `snipsnap/capture`:
// - <15ms Full-Screen & Region capture via Win32 BitBlt + WIC PNG encoder (replaces PowerShell)
// - Native Win32 Interactive Capture & Recording Overlay with 8 resize grips, dimension badge, [Capture], [Record], and [Cancel] buttons
// - <5ms Native Win32 Clipboard image/file copy & paste (CF_DIB, PNG format, CF_HDROP)
// - Native Windows Screen & Area Recording via Media Foundation IMFSinkWriter (H.264 MP4) with WDA_EXCLUDEFROMCAPTURE floating HUD
// - Video Frame Extraction & Video Trimming via IMFSourceReader / IMFSinkWriter

#include "capture_handler.h"
#include "win_capture_internal.h"
// Gene - Dec, 26, 2026: include extracted interactive overlay, screen recorder, and video player units
// #include "win_interactive_overlay.h"
// #include "win_screen_recorder.h"
#include "win_interactive_overlay.h"
#include "win_screen_recorder.h"
#include "win_video_player.h"

// Gene - Nov, 13, 2026: Added WASAPI audio headers, Flutter plugin registrar/texture registrar headers, and helpers for window visibility, URI encoding, and audio device enumeration.
// Old implementation:
// #include <windows.h>
// #include <windowsx.h>
// #include <shlobj.h>
// #include <wincodec.h>
// #include <mfapi.h>
// #include <mfidl.h>
// #include <mfreadwrite.h>
// #include <mferror.h>
// #include <wrl/client.h>
//
// #include <flutter/method_channel.h>
// #include <flutter/standard_method_codec.h>
//
// #include <algorithm>
// #include <atomic>
// #include <chrono>
// #include <cmath>
// #include <cstring>
// #include <functional>
// #include <memory>
// #include <mutex>
// #include <sstream>
// #include <string>
// #include <thread>
// #include <vector>
#include <windows.h>
// Gene - Nov, 22, 2026: Explicitly include oleauto.h (for VariantInit) and climits (for INT_MAX/UINT_MAX overflow checks).
#include <oleauto.h>
#include <windowsx.h>
#include <shlobj.h>
// Gene - Nov, 24, 2026: Added dwmapi, knownfolders, shellapi, dxgi_capture, resource, and snipsnap_core headers for DXGI capture, native hotkeys, tray icon, dark titlebar, Known Folders, and Rust pixel/audio ops.
#include <dwmapi.h>
#include <knownfolders.h>
#include <shellapi.h>
#include <wincodec.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
// Gene - Nov, 13, 2026: Explicitly include propsys.h and mmreg.h for IPropertyStore and WAVEFORMATEXTENSIBLE across Windows SDK versions.
#include <propsys.h>
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <wrl/client.h>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>
#include <flutter/texture_registrar.h>

#include <algorithm>
// Gene - Nov, 24, 2026: Include <array> for WinVideoTexturePlayer::decode_pool.
#include <array>
#include <atomic>
#include <chrono>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <utility>
#include <vector>

// Gene - Nov, 20, 2026: Native Windows scrolling capture engine backed by Rust snipsnap_core staticlib.
// Gene - Dec, 01, 2026: Include crash_reporter.h for zero-overhead native breadcrumbs and logs path lookup.
#include "crash_reporter.h"
#include "dxgi_capture.h"
// Gene - Dec, 20, 2026: floating pin window helpers
#include "pin_window.h"
// Gene - Dec, 26, 2026: quick-access floating overlay manager
#include "quick_access_overlay.h"
#include "resource.h"
#include "scrolling_capture_engine.h"
#include "snipsnap_core.h"
// Gene - Dec, 26, 2026: include native Video Studio exporter and webcam recorder
// #include "video_studio_exporter.h"
#include "video_studio_exporter.h"
#include "webcam_recorder.h"

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

// Gene - Dec, 26, 2026: moved platform queue, tray, hotkeys, precapture, audio enum, WIC PNG, and clipboard helpers to win_platform_clipboard.cpp

using namespace snipsnap_win;

namespace {

using Microsoft::WRL::ComPtr;

// Gene - Dec, 26, 2026: moved interactive overlay to win_interactive_overlay.cpp
// Gene - Dec, 26, 2026: moved screen recorder and CreateHardwareMfAttributes to win_screen_recorder.cpp
// Gene - Dec, 26, 2026: moved video editing and texture player to win_video_player.cpp

// Gene - Dec, 26, 2026: parse studio export recipe maps and manage VideoStudioExporter worker lifecycle
std::mutex g_studio_export_mutex;
std::shared_ptr<VideoStudioExporter> g_active_studio_exporter;
std::thread g_studio_export_thread;

std::string MapGetStr(const EncodableMap* m, const char* k1, const char* k2) {
  if (!m) return "";
  auto find_key = [&](const char* k) -> std::string {
    if (!k) return "";
    auto it = m->find(EncodableValue(k));
    if (it == m->end()) return "";
    if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
    return "";
  };
  std::string val = find_key(k1);
  return !val.empty() ? val : find_key(k2);
}

int64_t MapGetInt64(const EncodableMap* m, const char* k1, const char* k2,
                    int64_t fallback = 0) {
  if (!m) return fallback;
  auto lookup = [&](const char* k, int64_t* out) -> bool {
    if (!k) return false;
    auto it = m->find(EncodableValue(k));
    if (it == m->end()) return false;
    if (const auto* i64 = std::get_if<int64_t>(&it->second)) {
      *out = *i64;
      return true;
    }
    if (const auto* i32 = std::get_if<int32_t>(&it->second)) {
      *out = static_cast<int64_t>(*i32);
      return true;
    }
    if (const auto* d = std::get_if<double>(&it->second)) {
      if (std::isfinite(*d)) {
        *out = static_cast<int64_t>(std::llround(*d));
        return true;
      }
    }
    return false;
  };
  int64_t out = fallback;
  if (lookup(k1, &out)) return out;
  if (lookup(k2, &out)) return out;
  return fallback;
}

double MapGetDouble(const EncodableMap* m, const char* k1, const char* k2,
                    double fallback = 0.0) {
  if (!m) return fallback;
  auto lookup = [&](const char* k, double* out) -> bool {
    if (!k) return false;
    auto it = m->find(EncodableValue(k));
    if (it == m->end()) return false;
    if (const auto* d = std::get_if<double>(&it->second)) {
      if (std::isfinite(*d)) {
        *out = *d;
        return true;
      }
    }
    if (const auto* i32 = std::get_if<int32_t>(&it->second)) {
      *out = static_cast<double>(*i32);
      return true;
    }
    if (const auto* i64 = std::get_if<int64_t>(&it->second)) {
      *out = static_cast<double>(*i64);
      return true;
    }
    return false;
  };
  double out = fallback;
  if (lookup(k1, &out)) return out;
  if (lookup(k2, &out)) return out;
  return fallback;
}

bool MapGetBool(const EncodableMap* m, const char* k1, const char* k2,
                bool fallback = false) {
  if (!m) return fallback;
  auto lookup = [&](const char* k, bool* out) -> bool {
    if (!k) return false;
    auto it = m->find(EncodableValue(k));
    if (it == m->end()) return false;
    if (const auto* b = std::get_if<bool>(&it->second)) {
      *out = *b;
      return true;
    }
    return false;
  };
  bool out = fallback;
  if (lookup(k1, &out)) return out;
  if (lookup(k2, &out)) return out;
  return fallback;
}

const EncodableValue* MapFindEither(const EncodableMap* m, const char* k1,
                                    const char* k2) {
  if (!m) return nullptr;
  if (k1) {
    auto it = m->find(EncodableValue(k1));
    if (it != m->end()) return &it->second;
  }
  if (k2) {
    auto it = m->find(EncodableValue(k2));
    if (it != m->end()) return &it->second;
  }
  return nullptr;
}

bool ParseStudioExportRecipe(const EncodableMap* args,
                             StudioExportRecipe* out_recipe) {
  if (!args || !out_recipe) return false;
  std::string video_utf8 = MapGetStr(args, "videoPath", "video_path");
  std::string target_utf8 = MapGetStr(args, "targetPath", "target_path");
  if (video_utf8.empty() || target_utf8.empty()) return false;

  int out_w = static_cast<int>(
      MapGetInt64(args, "outputWidth", "output_width", 0));
  int out_h = static_cast<int>(
      MapGetInt64(args, "outputHeight", "output_height", 0));
  if (out_w < 16 || out_h < 16) return false;

  StudioExportRecipe recipe;
  recipe.video_path = Utf8ToWide(video_utf8);
  recipe.target_path = Utf8ToWide(target_utf8);
  recipe.start_ms =
      std::max<int64_t>(0, MapGetInt64(args, "startMs", "start_ms", 0));
  recipe.end_ms =
      std::max<int64_t>(0, MapGetInt64(args, "endMs", "end_ms", 0));
  recipe.output_width = out_w;
  recipe.output_height = out_h;
  recipe.video_rect = StudioVideoRect{0.0, 0.0, static_cast<double>(out_w),
                                      static_cast<double>(out_h), 0.0};

  if (const auto* vr_val = MapFindEither(args, "videoRect", "video_rect")) {
    if (const auto* vr = std::get_if<EncodableMap>(vr_val)) {
      double rx = MapGetDouble(vr, "x", "x", 0.0);
      double ry = MapGetDouble(vr, "y", "y", 0.0);
      double rw =
          MapGetDouble(vr, "width", "width", static_cast<double>(out_w));
      double rh =
          MapGetDouble(vr, "height", "height", static_cast<double>(out_h));
      double cr =
          std::max(0.0, MapGetDouble(vr, "cornerRadius", "corner_radius", 0.0));
      if (rw > 0.0 && rh > 0.0) {
        recipe.video_rect = StudioVideoRect{rx, ry, rw, rh, cr};
      } else {
        recipe.video_rect.corner_radius = cr;
      }
    }
  }

  if (const auto* bg_val =
          MapFindEither(args, "backdropPngBytes", "backdrop_png_bytes")) {
    if (const auto* bytes = std::get_if<std::vector<uint8_t>>(bg_val)) {
      recipe.backdrop_png_bytes = *bytes;
    }
  }

  recipe.zoom_enabled = MapGetBool(args, "zoomEnabled", "zoom_enabled", false);
  if (const auto* zs_val =
          MapFindEither(args, "zoomSegments", "zoom_segments")) {
    if (const auto* zs_list = std::get_if<EncodableList>(zs_val)) {
      for (const auto& item : *zs_list) {
        const auto* sm = std::get_if<EncodableMap>(&item);
        if (!sm) continue;
        int64_t s_ms =
            std::max<int64_t>(0, MapGetInt64(sm, "startMs", "start_ms", -1));
        int64_t e_ms = MapGetInt64(sm, "endMs", "end_ms", -1);
        if (e_ms <= s_ms) continue;
        StudioZoomSegment seg;
        seg.id = MapGetStr(sm, "id", "id");
        seg.start_ms = s_ms;
        seg.end_ms = e_ms;
        seg.focus_x =
            std::clamp(MapGetDouble(sm, "focusX", "focus_x", 0.5), 0.0, 1.0);
        seg.focus_y =
            std::clamp(MapGetDouble(sm, "focusY", "focus_y", 0.5), 0.0, 1.0);
        seg.zoom_scale = std::clamp(
            MapGetDouble(sm, "zoomScale", "zoom_scale", 1.75), 1.2, 2.5);
        seg.is_auto_generated =
            MapGetBool(sm, "isAutoGenerated", "is_auto_generated", false);
        recipe.zoom_segments.push_back(std::move(seg));
      }
    }
  }
  std::sort(recipe.zoom_segments.begin(), recipe.zoom_segments.end(),
            [](const StudioZoomSegment& a, const StudioZoomSegment& b) {
              return a.start_ms < b.start_ms;
            });

  if (const auto* ce_val =
          MapFindEither(args, "clickEvents", "click_events")) {
    if (const auto* ce_list = std::get_if<EncodableList>(ce_val)) {
      for (const auto& item : *ce_list) {
        const auto* cm = std::get_if<EncodableMap>(&item);
        if (!cm) continue;
        int64_t ts = MapGetInt64(cm, "timestampMs", "timestamp_ms", -1);
        if (ts < 0) continue;
        StudioClickEvent ev;
        ev.timestamp_ms = ts;
        ev.x = std::clamp(MapGetDouble(cm, "x", "x", 0.5), 0.0, 1.0);
        ev.y = std::clamp(MapGetDouble(cm, "y", "y", 0.5), 0.0, 1.0);
        std::string btn = MapGetStr(cm, "button", "button");
        ev.button = (btn == "right") ? "right" : "left";
        recipe.click_events.push_back(std::move(ev));
      }
    }
  }
  std::sort(recipe.click_events.begin(), recipe.click_events.end(),
            [](const StudioClickEvent& a, const StudioClickEvent& b) {
              return a.timestamp_ms < b.timestamp_ms;
            });

  recipe.keystrokes_enabled =
      MapGetBool(args, "keystrokesEnabled", "keystrokes_enabled", false);
  recipe.keystroke_position =
      MapGetStr(args, "keystrokePosition", "keystroke_position");
  if (recipe.keystroke_position.empty()) {
    recipe.keystroke_position = "bottomCenter";
  }

  if (const auto* ke_val =
          MapFindEither(args, "keystrokeEvents", "keystroke_events")) {
    if (const auto* ke_list = std::get_if<EncodableList>(ke_val)) {
      for (const auto& item : *ke_list) {
        const auto* km = std::get_if<EncodableMap>(&item);
        if (!km) continue;
        int64_t ts = MapGetInt64(km, "timestampMs", "timestamp_ms", -1);
        if (ts < 0) continue;
        StudioKeystrokeEvent ev;
        ev.timestamp_ms = ts;
        ev.display_label = MapGetStr(km, "displayLabel", "display_label");
        if (const auto* keys_val = MapFindEither(km, "keys", "keys")) {
          if (const auto* keys_list = std::get_if<EncodableList>(keys_val)) {
            for (const auto& k_item : *keys_list) {
              if (const auto* ks = std::get_if<std::string>(&k_item)) {
                if (!ks->empty()) ev.keys.push_back(*ks);
              }
            }
          }
        }
        if (ev.keys.empty() && !ev.display_label.empty()) {
          ev.keys.push_back(ev.display_label);
        }
        if (ev.keys.empty()) continue;
        recipe.keystroke_events.push_back(std::move(ev));
      }
    }
  }
  std::sort(recipe.keystroke_events.begin(), recipe.keystroke_events.end(),
            [](const StudioKeystrokeEvent& a, const StudioKeystrokeEvent& b) {
              return a.timestamp_ms < b.timestamp_ms;
            });

  // Gene - Dec, 26, 2026: parse optional webcamPath and webcamConfig for studio compositing
  std::string cam_utf8 = MapGetStr(args, "webcamPath", "webcam_path");
  if (!cam_utf8.empty()) {
    recipe.webcam_path = Utf8ToWide(cam_utf8);
  }
  if (const auto* wc_val =
          MapFindEither(args, "webcamConfig", "webcam_config")) {
    if (const auto* wc = std::get_if<EncodableMap>(wc_val)) {
      recipe.webcam.enabled = MapGetBool(wc, "enabled", "enabled", true);
      std::string raw_shape = MapGetStr(wc, "shape", "shape");
      if (raw_shape == "roundedRect" || raw_shape == "square") {
        recipe.webcam.shape = raw_shape;
      } else {
        recipe.webcam.shape = "circle";
      }
      std::string raw_corner = MapGetStr(wc, "corner", "corner");
      if (raw_corner == "bottomRight" || raw_corner == "topLeft" ||
          raw_corner == "topRight") {
        recipe.webcam.corner = raw_corner;
      } else {
        recipe.webcam.corner = "bottomLeft";
      }
      double raw_size = MapGetDouble(wc, "sizeRatio", "size_ratio", 0.22);
      recipe.webcam.size_ratio = std::clamp(raw_size, 0.12, 0.34);
      recipe.webcam.mirrored = MapGetBool(wc, "mirrored", "mirrored", true);
      recipe.webcam.show_border =
          MapGetBool(wc, "showBorder", "show_border", true);
      recipe.webcam.shrink_during_zoom =
          MapGetBool(wc, "shrinkDuringZoom", "shrink_during_zoom", true);
      double raw_margin = MapGetDouble(wc, "marginRatio", "margin_ratio", 0.04);
      recipe.webcam.margin_ratio = std::clamp(raw_margin, 0.0, 0.12);
    }
  }

  recipe.is_dark = MapGetBool(args, "isDark", "is_dark", false);
  int fps_val = static_cast<int>(MapGetInt64(args, "fps", "gif_fps", 15));
  if (fps_val == 15) {
    fps_val = static_cast<int>(MapGetInt64(args, "gifFps", "gif_fps", 15));
  }
  recipe.gif_fps = std::clamp(fps_val, 1, 30);

  int max_w = static_cast<int>(
      MapGetInt64(args, "maxWidth", "gif_max_width", 0));
  if (max_w == 0) {
    max_w = static_cast<int>(
        MapGetInt64(args, "gifMaxWidth", "gif_max_width", 0));
  }
  recipe.gif_max_width = std::max(0, max_w);

  *out_recipe = std::move(recipe);
  return true;
}

void CancelActiveStudioExport() {
  std::shared_ptr<VideoStudioExporter> active;
  {
    std::lock_guard<std::mutex> lock(g_studio_export_mutex);
    active = g_active_studio_exporter;
  }
  if (active) {
    active->Cancel();
  }
}

void StartStudioExportSession(const StudioExportRecipe& recipe, bool as_gif,
                              std::unique_ptr<CaptureMethodResult> result) {
  CancelActiveStudioExport();
  if (g_studio_export_thread.joinable()) {
    g_studio_export_thread.join();
  }

  auto exporter = std::make_shared<VideoStudioExporter>();
  {
    std::lock_guard<std::mutex> lock(g_studio_export_mutex);
    g_active_studio_exporter = exporter;
  }

  PlatformSafeResult shared_res(std::move(result));
  std::string target_utf8 = WideToUtf8(recipe.target_path);

  g_studio_export_thread = std::thread(
      [exporter, recipe, as_gif, target_utf8, shared_res]() {
        auto on_progress = [](double progress) {
          EncodableMap prog;
          prog[EncodableValue("progress")] = EncodableValue(progress);
          InvokeDartMethod("onStudioExportProgress", EncodableValue(prog));
        };
        bool ok = as_gif ? exporter->ExportGif(recipe, on_progress)
                         : exporter->ExportMp4(recipe, on_progress);
        {
          std::lock_guard<std::mutex> lock(g_studio_export_mutex);
          if (g_active_studio_exporter == exporter) {
            g_active_studio_exporter.reset();
          }
        }
        PostToPlatformThread([shared_res, ok, target_utf8]() {
          if (!shared_res) return;
          if (ok) {
            shared_res->Success(EncodableValue(target_utf8));
          } else {
            shared_res->Success(EncodableValue());
          }
        });
      });
}

}  // namespace

// Gene - Dec, 26, 2026: moved PostToPlatformThread to win_platform_clipboard.cpp

void RegisterCaptureHandler(flutter::FlutterEngine* engine) {
  RecordCrashBreadcrumb("RegisterCaptureHandler");
  InitPlatformTaskQueue();
  auto gate = std::make_shared<EngineGate>();
  gate->engine = engine;
  // Gene - Nov, 13, 2026: Obtain PluginRegistrarWindows for TextureRegistrar and native window handle.
  auto registrar_ref = engine->GetRegistrarForPlugin("SnipSnapCapturePlugin");
  auto* registrar =
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar_ref);
  gate->registrar = registrar;
  gate->texture_registrar = registrar ? registrar->texture_registrar() : nullptr;
  gate->channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      engine->messenger(), kChannelName,
      &flutter::StandardMethodCodec::GetInstance());
  Gate() = gate;

  // Gene - Nov, 24, 2026: Cache main HWND, install tray icon, register single-instance message, and warm WASAPI audio cache off-thread.
  g_main_hwnd = FindMainAppHwnd();
  g_show_window_msg =
      ::RegisterWindowMessageW(L"dev.genexis.snipsnap.ShowWindow");
  InstallTrayIcon(g_main_hwnd);
  // Gene - Dec, 26, 2026: create quick-access overlay manager and marshal actions via PostToPlatformThread
  g_quick_access_manager = std::make_unique<QuickAccessOverlayManager>(
      [](const std::string& id, const std::string& action) {
        EncodableMap action_args;
        action_args[EncodableValue("id")] = EncodableValue(id);
        action_args[EncodableValue("action")] = EncodableValue(action);
        InvokeDartMethod("onQuickAccessAction", EncodableValue(action_args));
      });
  if (!g_audio_refresh_in_flight.exchange(true)) {
    EnumerateWindowsAudioDevicesWorker(nullptr, false);
  }

  gate->channel->SetMethodCallHandler(
      [](const flutter::MethodCall<EncodableValue>& call,
         std::unique_ptr<CaptureMethodResult> result) {
        const std::string& method = call.method_name();
        const auto* args = std::get_if<EncodableMap>(call.arguments());

        auto get_str = [&](const char* key) -> std::string {
          if (!args) return "";
          auto it = args->find(EncodableValue(key));
          if (it == args->end()) return "";
          if (const auto* s = std::get_if<std::string>(&it->second)) return *s;
          return "";
        };

        auto get_double = [&](const char* key, double fallback = 0.0) -> double {
          if (!args) return fallback;
          auto it = args->find(EncodableValue(key));
          if (it == args->end()) return fallback;
          if (const auto* d = std::get_if<double>(&it->second)) return *d;
          if (const auto* i = std::get_if<int32_t>(&it->second)) {
            return static_cast<double>(*i);
          }
          if (const auto* i64 = std::get_if<int64_t>(&it->second)) {
            return static_cast<double>(*i64);
          }
          return fallback;
        };

        auto get_bool = [&](const char* key, bool fallback = false) -> bool {
          if (!args) return fallback;
          auto it = args->find(EncodableValue(key));
          if (it == args->end()) return fallback;
          if (const auto* b = std::get_if<bool>(&it->second)) return *b;
          return fallback;
        };

        // Gene - Nov, 13, 2026: Added 64-bit integer helper, window visibility, audio enumeration, mic permission/mute handlers.
        auto get_int64 = [&](const char* key, int64_t fallback = 0) -> int64_t {
          if (!args) return fallback;
          auto it = args->find(EncodableValue(key));
          if (it == args->end()) return fallback;
          if (const auto* i64 = std::get_if<int64_t>(&it->second)) return *i64;
          if (const auto* i = std::get_if<int32_t>(&it->second)) {
            return static_cast<int64_t>(*i);
          }
          if (const auto* d = std::get_if<double>(&it->second)) {
            return static_cast<int64_t>(std::llround(*d));
          }
          return fallback;
        };

        if (method == "screenCaptureAuthorized" ||
            method == "accessibilityAuthorized" ||
            method == "microphoneAuthorized" ||
            method == "requestMicrophoneAccess") {
          result->Success(EncodableValue(true));
          return;
        }

        // Gene - Dec, 26, 2026: wire Media Foundation camera listing and authorization handlers
        if (method == "listVideoInputDevices") {
          PlatformSafeResult shared_res(std::move(result));
          std::thread([shared_res]() {
            auto devices = ListVideoInputDevices();
            PostToPlatformThread([shared_res, devices = std::move(devices)]() {
              if (!shared_res) return;
              EncodableList out;
              out.reserve(devices.size());
              for (const auto& dev : devices) {
                EncodableMap item;
                item[EncodableValue("id")] = EncodableValue(dev.id);
                item[EncodableValue("name")] = EncodableValue(dev.name);
                item[EncodableValue("isDefault")] =
                    EncodableValue(dev.is_default);
                out.push_back(EncodableValue(item));
              }
              shared_res->Success(EncodableValue(out));
            });
          }).detach();
          return;
        }

        if (method == "cameraAuthorized" || method == "requestCameraAccess") {
          PlatformSafeResult shared_res(std::move(result));
          std::thread([shared_res]() {
            bool ok = CheckCameraAuthorized();
            PostToPlatformThread([shared_res, ok]() {
              if (shared_res) shared_res->Success(EncodableValue(ok));
            });
          }).detach();
          return;
        }

        // Gene - Nov, 24, 2026: Native Win32 hotkeys, dark titlebar, Known Folder Desktop lookup, tray behavior, and non-blocking audio enumeration.
        if (method == "registerWindowsHotKeys") {
          EncodableList failed;
          if (args) {
            auto it = args->find(EncodableValue("entries"));
            if (it != args->end()) {
              if (const auto* entries = std::get_if<EncodableList>(&it->second)) {
                failed = RegisterNativeHotKeys(*entries);
              }
            }
          }
          result->Success(EncodableValue(failed));
          return;
        }

        if (method == "unregisterWindowsHotKeys") {
          UnregisterAllNativeHotKeys();
          result->Success(EncodableValue(true));
          return;
        }

        // Gene - Dec, 26, 2026: sync theme change to active quick-access cards
        // if (method == "setWindowTheme") {
        //   SetMainWindowDarkMode(get_bool("darkMode", true));
        //   result->Success(EncodableValue(true));
        //   return;
        // }
        if (method == "setWindowTheme") {
          bool dark_mode = get_bool("darkMode", get_bool("isDark", true));
          SetMainWindowDarkMode(dark_mode);
          if (g_quick_access_manager) {
            g_quick_access_manager->SetTheme(dark_mode);
          }
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "isMainWindowFrontmost") {
          HWND main_hwnd = FindMainAppHwnd();
          bool frontmost = main_hwnd != nullptr && ::IsWindow(main_hwnd) &&
                           ::IsWindowVisible(main_hwnd) &&
                           !::IsIconic(main_hwnd) &&
                           ::GetForegroundWindow() == main_hwnd;
          result->Success(EncodableValue(frontmost));
          return;
        }

        if (method == "getKnownDesktopPath") {
          std::string desktop = GetKnownDesktopPathUtf8();
          if (!desktop.empty()) {
            result->Success(EncodableValue(desktop));
          } else {
            result->Success(EncodableValue());
          }
          return;
        }

        // Gene - Dec, 01, 2026: Expose native Windows crash logs path and Dart-to-native crash breadcrumb forwarding.
        if (method == "getCrashLogsDirectory") {
          std::string logs_dir = GetCrashLogsDirectoryUtf8();
          if (!logs_dir.empty()) {
            result->Success(EncodableValue(logs_dir));
          } else {
            result->Success(EncodableValue());
          }
          return;
        }

        if (method == "recordNativeBreadcrumb") {
          std::string msg = get_str("message");
          if (!msg.empty()) {
            RecordCrashBreadcrumb(msg.c_str());
          }
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "setCloseToTray") {
          g_close_to_tray.store(get_bool("enabled", true));
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "setMainWindowVisible") {
          SetMainWindowVisible(get_bool("visible", true));
          result->Success(EncodableValue());
          return;
        }

        // Old synchronous listAudioInputDevices retained commented per policy:
        // if (method == "listAudioInputDevices") {
        //   result->Success(EncodableValue(EnumerateWindowsAudioInputDevices()));
        //   return;
        // }
        if (method == "listAudioInputDevices") {
          EncodableList cached = BuildAudioDeviceListFromCache();
          if (!cached.empty()) {
            if (!g_audio_refresh_in_flight.exchange(true)) {
              EnumerateWindowsAudioDevicesWorker(nullptr, false);
            }
            result->Success(EncodableValue(cached));
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          g_audio_refresh_in_flight.store(true);
          EnumerateWindowsAudioDevicesWorker(shared_res, false);
          return;
        }

        if (method == "setRecordingMicrophoneMuted") {
          bool muted = get_bool("muted", false);
          // Gene - Dec, 26, 2026: use helper from win_screen_recorder.h instead of direct g_recorder access
          // g_recorder.mic_muted.store(muted);
          // RefreshRecordingHudWindow();
          SetWinRecordingMicMuted(muted);
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "captureFullScreen") {
          RecordCrashBreadcrumb("captureFullScreen:enter");
          std::string target = get_str("targetPath");
          if (target.empty()) {
            result->Error("bad_args", "targetPath missing");
            return;
          }
          // Gene - Nov, 24, 2026: Prefer WM_HOTKEY precapture snapshot when available; otherwise use DXGI fast single-monitor capture with GDI fallback.
          // Old implementation:
          // RECT mon = GetCursorMonitorScreenRect();
          // int vx = static_cast<int>(mon.left);
          // int vy = static_cast<int>(mon.top);
          // int vw = static_cast<int>(mon.right - mon.left);
          // int vh = static_cast<int>(mon.bottom - mon.top);
          // std::vector<uint8_t> bgra;
          // if (vw > 0 && vh > 0 && CaptureScreenRectBgra(vx, vy, vw, vh, &bgra)) {
          HMONITOR hmon = nullptr;
          RECT mon = {};
          std::vector<uint8_t> bgra;
          bool captured = ConsumePrecaptureSingleMonitor(&hmon, &mon, &bgra);
          int vw = static_cast<int>(mon.right - mon.left);
          int vh = static_cast<int>(mon.bottom - mon.top);
          if (!captured) {
            POINT pt = {};
            if (!::GetCursorPos(&pt)) {
              pt.x = 0;
              pt.y = 0;
            }
            hmon = ::MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
            MONITORINFO mi = {};
            mi.cbSize = sizeof(mi);
            if (hmon && ::GetMonitorInfoW(hmon, &mi)) {
              mon = mi.rcMonitor;
            } else {
              mon = GetCursorMonitorScreenRect();
            }
            vw = static_cast<int>(mon.right - mon.left);
            vh = static_cast<int>(mon.bottom - mon.top);
            captured =
                (vw > 0 && vh > 0 && CaptureSingleMonitorFast(hmon, mon, &bgra));
          }
          if (captured && vw > 0 && vh > 0 && !bgra.empty()) {
            PlatformSafeResult shared_res(std::move(result));
            std::wstring target_w = Utf8ToWide(target);
            std::thread([pixels = std::move(bgra), vw, vh, target, target_w,
                         shared_res]() mutable {
              RecordCrashBreadcrumb("captureFullScreen:save_start");
              HRESULT co_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
              bool did_init = (co_hr == S_OK || co_hr == S_FALSE);
              bool ok = SaveBgraToPngFile(pixels.data(), vw, vh, vw * 4,
                                          target_w);
              if (did_init) {
                ::CoUninitialize();
              }
              RecordCrashBreadcrumb(ok ? "captureFullScreen:save_ok"
                                       : "captureFullScreen:save_fail");
              PostToPlatformThread([shared_res, ok, target]() {
                RecordCrashBreadcrumb("captureFullScreen:reply");
                if (!shared_res) return;
                if (ok) {
                  shared_res->Success(EncodableValue(target));
                } else {
                  shared_res->Success(EncodableValue());
                }
              });
            }).detach();
          } else {
            RecordCrashBreadcrumb("captureFullScreen:empty_or_failed");
            result->Success(EncodableValue());
          }
          return;
        }

        // Gene - Dec, 26, 2026: parse keepMainWindowHidden in captureInteractive and validate virtual-screen bounds in captureRect
        // if (method == "captureInteractive") {
        //   RecordCrashBreadcrumb("captureInteractive:enter");
        //   std::string target = get_str("targetPath");
        //   std::string initial_mode = get_str("initialMode");
        //   if (initial_mode.empty()) initial_mode = "capture";
        //   if (target.empty()) {
        //     result->Error("bad_args", "targetPath missing");
        //     return;
        //   }
        //   int initial_fps = static_cast<int>(get_double("initialFps", 60.0));
        //   bool initial_mic = get_bool("initialRecordMic", false);
        //   std::string initial_mic_id = get_str("initialMicDeviceId");
        //   bool initial_sys = get_bool("initialRecordSystemAudio", true);
        //   bool initial_cursor = get_bool("initialRecordCursor", true);
        //   bool initial_clicks = get_bool("initialHighlightClicks", true);
        //
        //   StartWin32InteractiveOverlay(
        //       Utf8ToWide(target), initial_mode, initial_fps, initial_mic,
        //       initial_mic_id, initial_sys, initial_cursor, initial_clicks,
        //       std::move(result));
        //   return;
        // }
        if (method == "captureInteractive") {
          RecordCrashBreadcrumb("captureInteractive:enter");
          std::string target = get_str("targetPath");
          std::string initial_mode = get_str("initialMode");
          if (initial_mode.empty()) initial_mode = "capture";
          if (target.empty()) {
            result->Error("bad_args", "targetPath missing");
            return;
          }
          int initial_fps = static_cast<int>(get_double("initialFps", 60.0));
          bool initial_mic = get_bool("initialRecordMic", false);
          std::string initial_mic_id = get_str("initialMicDeviceId");
          bool initial_sys = get_bool("initialRecordSystemAudio", true);
          bool initial_cursor = get_bool("initialRecordCursor", true);
          bool initial_clicks = get_bool("initialHighlightClicks", true);
          bool keep_main_window_hidden = get_bool("keepMainWindowHidden", false);

          StartWin32InteractiveOverlay(
              Utf8ToWide(target), initial_mode, initial_fps, initial_mic,
              initial_mic_id, initial_sys, initial_cursor, initial_clicks,
              keep_main_window_hidden, std::move(result));
          return;
        }

        // Gene - Nov, 24, 2026: Use DXGI fast capture and offload PNG encoding off the Win32 platform thread in captureRect.
        // Old implementation:
        // if (method == "captureRect") {
        //   int rx = static_cast<int>(std::round(get_double("x")));
        //   int ry = static_cast<int>(std::round(get_double("y")));
        //   int rw = static_cast<int>(std::round(get_double("width")));
        //   int rh = static_cast<int>(std::round(get_double("height")));
        //   std::vector<uint8_t> bgra;
        //   std::vector<uint8_t> png;
        //   if (CaptureScreenRectBgra(rx, ry, rw, rh, &bgra) &&
        //       EncodeBgraToPngBytes(bgra.data(), rw, rh, rw * 4, &png)) {
        //     result->Success(EncodableValue(png));
        //   } else {
        //     result->Success(EncodableValue());
        //   }
        //   return;
        // }
        // Gene - Dec, 26, 2026: return empty when captureRect is outside the virtual desktop
        // if (method == "captureRect") {
        //   int rx = static_cast<int>(std::round(get_double("x")));
        //   int ry = static_cast<int>(std::round(get_double("y")));
        //   int rw = static_cast<int>(std::round(get_double("width")));
        //   int rh = static_cast<int>(std::round(get_double("height")));
        //   std::vector<uint8_t> bgra;
        //   if (rw > 0 && rh > 0 &&
        //       CaptureRectFast(rx, ry, rw, rh, false, false, nullptr, &bgra)) {
        //     PlatformSafeResult shared_res(std::move(result));
        //     std::thread(
        //         [pixels = std::move(bgra), rw, rh, shared_res]() mutable {
        //           HRESULT co_hr =
        //               ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        //           bool did_init = (co_hr == S_OK || co_hr == S_FALSE);
        //           std::vector<uint8_t> png;
        //           bool ok = EncodeBgraToPngBytes(pixels.data(), rw, rh, rw * 4,
        //                                          &png);
        //           if (did_init) ::CoUninitialize();
        //           PostToPlatformThread(
        //               [shared_res, ok, png = std::move(png)]() mutable {
        //                 if (!shared_res) return;
        //                 if (ok && !png.empty()) {
        //                   shared_res->Success(EncodableValue(png));
        //                 } else {
        //                   shared_res->Success(EncodableValue());
        //                 }
        //               });
        //         })
        //         .detach();
        //   } else {
        //     result->Success(EncodableValue());
        //   }
        //   return;
        // }
        if (method == "captureRect") {
          int rx = static_cast<int>(std::round(get_double("x")));
          int ry = static_cast<int>(std::round(get_double("y")));
          int rw = static_cast<int>(std::round(get_double("width")));
          int rh = static_cast<int>(std::round(get_double("height")));
          const int vx = ::GetSystemMetrics(SM_XVIRTUALSCREEN);
          const int vy = ::GetSystemMetrics(SM_YVIRTUALSCREEN);
          const int vw = ::GetSystemMetrics(SM_CXVIRTUALSCREEN);
          const int vh = ::GetSystemMetrics(SM_CYVIRTUALSCREEN);
          const RECT virt_rect = {vx, vy, vx + vw, vy + vh};
          const RECT req_rect = {rx, ry, rx + rw, ry + rh};
          RECT intersect = {};
          if (rw <= 0 || rh <= 0 || vw <= 0 || vh <= 0 ||
              !::IntersectRect(&intersect, &req_rect, &virt_rect)) {
            result->Success(EncodableValue());
            return;
          }
          std::vector<uint8_t> bgra;
          if (CaptureRectFast(rx, ry, rw, rh, false, false, nullptr, &bgra)) {
            PlatformSafeResult shared_res(std::move(result));
            std::thread(
                [pixels = std::move(bgra), rw, rh, shared_res]() mutable {
                  HRESULT co_hr =
                      ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
                  bool did_init = (co_hr == S_OK || co_hr == S_FALSE);
                  std::vector<uint8_t> png;
                  bool ok = EncodeBgraToPngBytes(pixels.data(), rw, rh, rw * 4,
                                                 &png);
                  if (did_init) ::CoUninitialize();
                  PostToPlatformThread(
                      [shared_res, ok, png = std::move(png)]() mutable {
                        if (!shared_res) return;
                        if (ok && !png.empty()) {
                          shared_res->Success(EncodableValue(png));
                        } else {
                          shared_res->Success(EncodableValue());
                        }
                      });
                })
                .detach();
          } else {
            result->Success(EncodableValue());
          }
          return;
        }

        // Gene - Nov, 20, 2026: Native Windows scrolling capture session MethodChannel commands backed by Rust snipsnap_core.
        if (method == "startScrollingCapture") {
          RecordCrashBreadcrumb("startScrollingCapture:enter");
          std::string target = get_str("targetPath");
          if (target.empty()) {
            result->Error("bad_args", "targetPath missing");
            return;
          }
          ScrollingCaptureConfig cfg;
          cfg.x = static_cast<int>(std::llround(get_double("x")));
          cfg.y = static_cast<int>(std::llround(get_double("y")));
          cfg.width = static_cast<int>(std::llround(get_double("width")));
          cfg.height = static_cast<int>(std::llround(get_double("height")));
          cfg.max_dimension =
              static_cast<int>(get_int64("maxDimension", 16000));
          cfg.axis_mode = static_cast<int>(get_int64("axisMode", 0));
          cfg.target_path = Utf8ToWide(target);
          cfg.target_path_utf8 = target;

          SetMainWindowVisible(false);
          if (g_scrolling_engine) {
            g_scrolling_engine->Cancel();
            g_scrolling_engine.reset();
          }
          g_scrolling_engine = std::make_unique<ScrollingCaptureEngine>();

          ScrollingCaptureCallbacks cbs;
          cbs.save_png = [](const uint8_t* bgra, int w, int h, int stride,
                            const std::wstring& path) -> bool {
            return SaveBgraToPngFile(bgra, w, h, stride, path);
          };
          cbs.on_progress = [](int width, int height, int frame_count, int axis,
                               int status, bool paused, bool auto_scrolling,
                               const std::string& warning) {
            PostToPlatformThread([width, height, frame_count, axis, status,
                                  paused, auto_scrolling, warning]() {
              EncodableMap m;
              m[EncodableValue("width")] = EncodableValue(width);
              m[EncodableValue("height")] = EncodableValue(height);
              m[EncodableValue("frameCount")] = EncodableValue(frame_count);
              m[EncodableValue("axis")] = EncodableValue(axis);
              m[EncodableValue("status")] = EncodableValue(status);
              m[EncodableValue("isPaused")] = EncodableValue(paused);
              m[EncodableValue("isAutoScrolling")] =
                  EncodableValue(auto_scrolling);
              if (!warning.empty()) {
                m[EncodableValue("warning")] = EncodableValue(warning);
              }
              InvokeDartMethod("onScrollingProgress", EncodableValue(m));
            });
          };
          cbs.on_completed = [](const std::string& path, int width, int height,
                                int frame_count, int axis, bool truncated) {
            PostToPlatformThread(
                [path, width, height, frame_count, axis, truncated]() {
                  SetMainWindowVisible(true);
                  EncodableMap m;
                  m[EncodableValue("path")] = EncodableValue(path);
                  m[EncodableValue("width")] = EncodableValue(width);
                  m[EncodableValue("height")] = EncodableValue(height);
                  m[EncodableValue("frameCount")] = EncodableValue(frame_count);
                  m[EncodableValue("axis")] = EncodableValue(axis);
                  m[EncodableValue("truncated")] = EncodableValue(truncated);
                  InvokeDartMethod("onScrollingCompleted", EncodableValue(m));
                });
          };
          cbs.on_cancel = []() {
            PostToPlatformThread([]() {
              SetMainWindowVisible(true);
              InvokeDartMethod("onScrollingCancel", EncodableValue());
            });
          };
          cbs.on_error = [](const std::string& message) {
            PostToPlatformThread([message]() {
              SetMainWindowVisible(true);
              EncodableMap m;
              m[EncodableValue("message")] = EncodableValue(message);
              InvokeDartMethod("onScrollingError", EncodableValue(m));
            });
          };

          bool started = g_scrolling_engine->Start(cfg, cbs);
          if (!started) {
            g_scrolling_engine.reset();
            SetMainWindowVisible(true);
          }
          result->Success(EncodableValue(started));
          return;
        }

        if (method == "setScrollingAutoMode") {
          if (g_scrolling_engine) {
            g_scrolling_engine->SetAutoScroll(get_bool("enabled", false));
          }
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "pauseScrollingCapture") {
          if (g_scrolling_engine) g_scrolling_engine->Pause();
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "resumeScrollingCapture") {
          if (g_scrolling_engine) g_scrolling_engine->Resume();
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "finishScrollingCapture") {
          if (g_scrolling_engine) g_scrolling_engine->Finish();
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "cancelScrollingCapture") {
          if (g_scrolling_engine) g_scrolling_engine->Cancel();
          result->Success(EncodableValue(true));
          return;
        }

        // Gene - Nov, 20, 2026: Worker-thread WIC PNG/JPEG encoders for RGBA pixel buffers edited via Rust FFI.
        if (method == "saveRgbaToPng") {
          std::string target = get_str("targetPath");
          int w = static_cast<int>(get_int64("width", 0));
          int h = static_cast<int>(get_int64("height", 0));
          std::vector<uint8_t> rgba;
          if (args) {
            auto it = args->find(EncodableValue("bytes"));
            if (it != args->end()) {
              if (const auto* vec = std::get_if<std::vector<uint8_t>>(&it->second)) {
                rgba = *vec;
              }
            }
          }
          if (target.empty() || w <= 0 || h <= 0 ||
              rgba.size() < static_cast<size_t>(w) * h * 4) {
            result->Success(EncodableValue(false));
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          std::wstring target_w = Utf8ToWide(target);
          std::thread([pixels = std::move(rgba), w, h, target_w,
                       shared_res]() mutable {
            // Convert RGBA -> BGRA in-place before passing to WIC BGRA PNG encoder.
            const size_t total = static_cast<size_t>(w) * h * 4;
            for (size_t i = 0; i < total; i += 4) {
              std::swap(pixels[i], pixels[i + 2]);
            }
            HRESULT co_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            bool did_init = SUCCEEDED(co_hr);
            bool ok = SaveBgraToPngFile(pixels.data(), w, h, w * 4, target_w);
            if (did_init) ::CoUninitialize();
            PostToPlatformThread([shared_res, ok]() {
              if (shared_res) shared_res->Success(EncodableValue(ok));
            });
          }).detach();
          return;
        }

        if (method == "encodeRgbaToJpg") {
          int w = static_cast<int>(get_int64("width", 0));
          int h = static_cast<int>(get_int64("height", 0));
          int quality = std::clamp(static_cast<int>(get_int64("quality", 90)), 10, 100);
          std::vector<uint8_t> rgba;
          if (args) {
            auto it = args->find(EncodableValue("bytes"));
            if (it != args->end()) {
              if (const auto* vec = std::get_if<std::vector<uint8_t>>(&it->second)) {
                rgba = *vec;
              }
            }
          }
          if (w <= 0 || h <= 0 || rgba.size() < static_cast<size_t>(w) * h * 4) {
            result->Success(EncodableValue());
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          std::thread([pixels = std::move(rgba), w, h, quality,
                       shared_res]() mutable {
            HRESULT co_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            bool did_init = SUCCEEDED(co_hr);
            std::vector<uint8_t> out_jpg;
            do {
              ComPtr<IWICImagingFactory> factory;
              if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                            CLSCTX_INPROC_SERVER,
                                            IID_PPV_ARGS(&factory)))) {
                break;
              }
              ComPtr<IStream> stream;
              if (FAILED(::CreateStreamOnHGlobal(nullptr, TRUE, &stream))) break;
              ComPtr<IWICBitmapEncoder> encoder;
              if (FAILED(factory->CreateEncoder(GUID_ContainerFormatJpeg,
                                                nullptr, &encoder))) {
                break;
              }
              if (FAILED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache))) {
                break;
              }
              ComPtr<IWICBitmapFrameEncode> frame;
              ComPtr<IPropertyBag2> props;
              if (FAILED(encoder->CreateNewFrame(&frame, &props))) break;
              if (props) {
                PROPBAG2 opt = {};
                opt.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
                VARIANT val;
                ::VariantInit(&val);
                val.vt = VT_R4;
                val.fltVal = static_cast<float>(quality) / 100.0f;
                props->Write(1, &opt, &val);
              }
              if (FAILED(frame->Initialize(props.Get()))) break;
              if (FAILED(frame->SetSize(static_cast<UINT>(w), static_cast<UINT>(h)))) {
                break;
              }
              WICPixelFormatGUID fmt = GUID_WICPixelFormat24bppBGR;
              if (FAILED(frame->SetPixelFormat(&fmt))) break;

              // Gene - Nov, 22, 2026: Alpha-composite semi-transparent/erased pixels onto white before 24bpp JPEG encoding, guard UINT size overflow, and trim trailing GlobalSize slack via STATSTG.
              // Old implementation:
              // const size_t px_count = static_cast<size_t>(w) * h;
              // std::vector<uint8_t> bgr(px_count * 3);
              // for (size_t i = 0; i < px_count; ++i) {
              //   bgr[i * 3 + 0] = pixels[i * 4 + 2];
              //   bgr[i * 3 + 1] = pixels[i * 4 + 1];
              //   bgr[i * 3 + 2] = pixels[i * 4 + 0];
              // }
              // UINT stride24 = static_cast<UINT>(w * 3);
              // if (FAILED(frame->WritePixels(static_cast<UINT>(h), stride24,
              //                               static_cast<UINT>(bgr.size()),
              //                               bgr.data()))) {
              //   break;
              // }
              // if (FAILED(frame->Commit())) break;
              // if (FAILED(encoder->Commit())) break;
              //
              // HGLOBAL hglobal = nullptr;
              // if (FAILED(::GetHGlobalFromStream(stream.Get(), &hglobal)) ||
              //     !hglobal) {
              //   break;
              // }
              // SIZE_T sz = ::GlobalSize(hglobal);
              // void* ptr = ::GlobalLock(hglobal);
              // if (ptr && sz > 0) {
              //   out_jpg.assign(static_cast<const uint8_t*>(ptr),
              //                  static_cast<const uint8_t*>(ptr) + sz);
              // }
              // if (ptr) ::GlobalUnlock(hglobal);
              const size_t px_count = static_cast<size_t>(w) * h;
              if (static_cast<size_t>(w) > UINT_MAX / 3 ||
                  px_count > UINT_MAX / 3) {
                break;
              }
              std::vector<uint8_t> bgr(px_count * 3);
              for (size_t i = 0; i < px_count; ++i) {
                uint8_t r = pixels[i * 4 + 0];
                uint8_t g = pixels[i * 4 + 1];
                uint8_t b = pixels[i * 4 + 2];
                uint8_t a = pixels[i * 4 + 3];
                if (a == 255) {
                  bgr[i * 3 + 0] = b;
                  bgr[i * 3 + 1] = g;
                  bgr[i * 3 + 2] = r;
                } else if (a == 0) {
                  bgr[i * 3 + 0] = 255;
                  bgr[i * 3 + 1] = 255;
                  bgr[i * 3 + 2] = 255;
                } else {
                  const int inv = 255 - static_cast<int>(a);
                  bgr[i * 3 + 0] = static_cast<uint8_t>(
                      (static_cast<int>(b) * a + 255 * inv + 127) / 255);
                  bgr[i * 3 + 1] = static_cast<uint8_t>(
                      (static_cast<int>(g) * a + 255 * inv + 127) / 255);
                  bgr[i * 3 + 2] = static_cast<uint8_t>(
                      (static_cast<int>(r) * a + 255 * inv + 127) / 255);
                }
              }
              UINT stride24 = static_cast<UINT>(w * 3);
              if (FAILED(frame->WritePixels(static_cast<UINT>(h), stride24,
                                            static_cast<UINT>(bgr.size()),
                                            bgr.data()))) {
                break;
              }
              if (FAILED(frame->Commit())) break;
              if (FAILED(encoder->Commit())) break;

              HGLOBAL hglobal = nullptr;
              if (FAILED(::GetHGlobalFromStream(stream.Get(), &hglobal)) ||
                  !hglobal) {
                break;
              }
              SIZE_T alloc_sz = ::GlobalSize(hglobal);
              SIZE_T sz = alloc_sz;
              STATSTG stat = {};
              if (SUCCEEDED(stream->Stat(&stat, STATFLAG_NONAME)) &&
                  stat.cbSize.QuadPart > 0) {
                sz = static_cast<SIZE_T>(
                    std::min<ULONGLONG>(stat.cbSize.QuadPart, alloc_sz));
              }
              void* ptr = ::GlobalLock(hglobal);
              if (ptr && sz > 0) {
                out_jpg.assign(static_cast<const uint8_t*>(ptr),
                               static_cast<const uint8_t*>(ptr) + sz);
              }
              if (ptr) ::GlobalUnlock(hglobal);
            } while (false);

            if (did_init) ::CoUninitialize();
            PostToPlatformThread([shared_res, out_jpg = std::move(out_jpg)]() mutable {
              if (!shared_res) return;
              if (!out_jpg.empty()) {
                shared_res->Success(EncodableValue(out_jpg));
              } else {
                shared_res->Success(EncodableValue());
              }
            });
          }).detach();
          return;
        }

        // Gene - Nov, 24, 2026: Offload clipboard encode/decode and file reads off the Win32 UI thread.
        // Old implementation:
        // if (method == "copyImageToClipboard") { ... CopyPngBytesToWin32Clipboard(...); ... }
        // if (method == "pasteImageFromClipboard") { ... PasteWin32ClipboardToPngFile(...); ... }
        if (method == "copyImageToClipboard") {
          // Gene - Dec, 01, 2026: Record breadcrumb before clipboard write.
          RecordCrashBreadcrumb("copyImageToClipboard:enter");
          std::vector<uint8_t> png_bytes;
          bool has_bytes = false;
          if (args) {
            auto bytes_it = args->find(EncodableValue("bytes"));
            if (bytes_it != args->end()) {
              if (const auto* bytes =
                      std::get_if<std::vector<uint8_t>>(&bytes_it->second)) {
                png_bytes = *bytes;
                has_bytes = true;
              }
            }
          }
          std::string file_path = has_bytes ? "" : get_str("filePath");
          if (!has_bytes && file_path.empty()) {
            result->Success(EncodableValue(false));
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          std::thread([has_bytes, png_bytes = std::move(png_bytes), file_path,
                       shared_res]() mutable {
            HRESULT co_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            bool did_init = (co_hr == S_OK || co_hr == S_FALSE);
            bool ok = false;
            if (has_bytes) {
              ok = CopyPngBytesToWin32Clipboard(png_bytes.data(),
                                                png_bytes.size());
            } else {
              HANDLE f = ::CreateFileW(Utf8ToWide(file_path).c_str(),
                                       GENERIC_READ, FILE_SHARE_READ, nullptr,
                                       OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL,
                                       nullptr);
              if (f != INVALID_HANDLE_VALUE) {
                DWORD sz = ::GetFileSize(f, nullptr);
                if (sz > 0 && sz != INVALID_FILE_SIZE) {
                  std::vector<uint8_t> buf(sz);
                  DWORD rd = 0;
                  BOOL read_ok = ::ReadFile(f, buf.data(), sz, &rd, nullptr);
                  ::CloseHandle(f);
                  if (read_ok && rd > 0) {
                    ok = CopyPngBytesToWin32Clipboard(buf.data(), rd);
                  }
                } else {
                  ::CloseHandle(f);
                }
              }
            }
            if (did_init) ::CoUninitialize();
            PostToPlatformThread([shared_res, ok]() {
              if (shared_res) shared_res->Success(EncodableValue(ok));
            });
          }).detach();
          return;
        }

        if (method == "pasteImageFromClipboard") {
          // Gene - Dec, 01, 2026: Record breadcrumb before clipboard read.
          RecordCrashBreadcrumb("pasteImageFromClipboard:enter");
          std::string target = get_str("targetPath");
          if (target.empty()) {
            result->Success(EncodableValue());
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          std::thread([target, shared_res]() {
            HRESULT co_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            bool did_init = (co_hr == S_OK || co_hr == S_FALSE);
            bool ok = PasteWin32ClipboardToPngFile(Utf8ToWide(target));
            if (did_init) ::CoUninitialize();
            PostToPlatformThread([shared_res, ok, target]() {
              if (!shared_res) return;
              if (ok) {
                shared_res->Success(EncodableValue(target));
              } else {
                shared_res->Success(EncodableValue());
              }
            });
          }).detach();
          return;
        }

        if (method == "copyFileToClipboard") {
          std::string file_path = get_str("filePath");
          bool ok = CopyFileToWin32Clipboard(Utf8ToWide(file_path));
          result->Success(EncodableValue(ok));
          return;
        }

        if (method == "startScreenRecording") {
          // Gene - Dec, 01, 2026: Record breadcrumb before starting screen recording.
          RecordCrashBreadcrumb("startScreenRecording:enter");
          std::string target = get_str("targetPath");
          std::string thumb = get_str("thumbnailPath");
          bool full_screen = get_bool("fullScreen", false);
          // Gene - Nov, 13, 2026: Respect passed monitor rect or cursor's active monitor when starting full-screen recording on Windows.
          // Old implementation:
          // int rx = full_screen ? ::GetSystemMetrics(SM_XVIRTUALSCREEN)
          //                      : static_cast<int>(std::round(get_double("x")));
          // int ry = full_screen ? ::GetSystemMetrics(SM_YVIRTUALSCREEN)
          //                      : static_cast<int>(std::round(get_double("y")));
          // int rw = full_screen
          //              ? ::GetSystemMetrics(SM_CXVIRTUALSCREEN)
          //              : static_cast<int>(std::round(get_double("width")));
          // int rh = full_screen
          //              ? ::GetSystemMetrics(SM_CYVIRTUALSCREEN)
          //              : static_cast<int>(std::round(get_double("height")));
          int arg_x = static_cast<int>(std::round(get_double("x")));
          int arg_y = static_cast<int>(std::round(get_double("y")));
          int arg_w = static_cast<int>(std::round(get_double("width")));
          int arg_h = static_cast<int>(std::round(get_double("height")));
          int rx = arg_x;
          int ry = arg_y;
          int rw = arg_w;
          int rh = arg_h;
          if (full_screen && (arg_w < 10 || arg_h < 10)) {
            POINT cursor_pt{};
            MONITORINFO mi{};
            mi.cbSize = sizeof(mi);
            if (::GetCursorPos(&cursor_pt) &&
                ::GetMonitorInfoW(
                    ::MonitorFromPoint(cursor_pt, MONITOR_DEFAULTTONEAREST),
                    &mi)) {
              rx = mi.rcMonitor.left;
              ry = mi.rcMonitor.top;
              rw = mi.rcMonitor.right - mi.rcMonitor.left;
              rh = mi.rcMonitor.bottom - mi.rcMonitor.top;
            } else {
              rx = ::GetSystemMetrics(SM_XVIRTUALSCREEN);
              ry = ::GetSystemMetrics(SM_YVIRTUALSCREEN);
              rw = ::GetSystemMetrics(SM_CXVIRTUALSCREEN);
              rh = ::GetSystemMetrics(SM_CYVIRTUALSCREEN);
            }
          }
          // Gene - Nov, 13, 2026: Default 60 FPS and forward mic device, system audio, cursor, click highlights, and countdown.
          // Old implementation:
          // int fps = static_cast<int>(get_double("fps", 30.0));
          // bool record_audio = get_bool("recordAudio", false);
          // bool ok = StartWinRecordingSession(Utf8ToWide(target),
          //                                    Utf8ToWide(thumb), rx, ry, rw, rh,
          //                                    fps, record_audio);
          int fps = static_cast<int>(get_double("fps", 60.0));
          bool record_audio = get_bool("recordAudio", false);
          std::string mic_id = get_str("microphoneDeviceId");
          bool record_sys_audio = get_bool("recordSystemAudio", true);
          bool record_cursor = get_bool("recordCursor", true);
          bool highlight_clicks = get_bool("highlightClicks", true);
          int countdown_seconds =
              static_cast<int>(get_double("countdownSeconds", 0.0));
          // Gene - Dec, 26, 2026: parse opt-in recordKeystrokes and webcam options
          bool record_keystrokes = get_bool("recordKeystrokes", false);
          bool record_webcam = get_bool("recordWebcam", false);
          std::string webcam_device_id = get_str("webcamDeviceId");
          std::string webcam_target_path = get_str("webcamTargetPath");
          bool webcam_mirrored = get_bool("webcamMirrored", true);

          // bool ok = StartWinRecordingSession(
          //     Utf8ToWide(target), Utf8ToWide(thumb), rx, ry, rw, rh, fps,
          //     record_audio, mic_id, record_sys_audio, record_cursor,
          //     highlight_clicks, countdown_seconds);
          // bool ok = StartWinRecordingSession(
          //     Utf8ToWide(target), Utf8ToWide(thumb), rx, ry, rw, rh, fps,
          //     record_audio, mic_id, record_sys_audio, record_cursor,
          //     highlight_clicks, countdown_seconds, record_keystrokes);
          bool ok = StartWinRecordingSession(
              Utf8ToWide(target), Utf8ToWide(thumb), rx, ry, rw, rh, fps,
              record_audio, mic_id, record_sys_audio, record_cursor,
              highlight_clicks, countdown_seconds, record_keystrokes,
              record_webcam, webcam_device_id, Utf8ToWide(webcam_target_path),
              webcam_mirrored);
          result->Success(EncodableValue(ok));
          return;
        }

        if (method == "pauseScreenRecording") {
          // Gene - Dec, 26, 2026: use helper from win_screen_recorder.h instead of direct g_recorder access
          // g_recorder.paused.store(true);
          // RefreshRecordingHudWindow();
          SetWinRecordingPaused(true);
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "resumeScreenRecording") {
          // Gene - Dec, 26, 2026: use helper from win_screen_recorder.h instead of direct g_recorder access
          // g_recorder.paused.store(false);
          // RefreshRecordingHudWindow();
          SetWinRecordingPaused(false);
          result->Success(EncodableValue(true));
          return;
        }

        if (method == "stopScreenRecording") {
          StopWinRecordingSession(false, std::move(result));
          return;
        }

        // Gene - Nov, 24, 2026: Support restoreWindow flag in cancelScreenRecording and offload extractVideoFrame off the UI thread.
        // Old implementation:
        // if (method == "cancelScreenRecording") {
        //   StopWinRecordingSession(true, std::move(result));
        //   return;
        // }
        // if (method == "extractVideoFrame") { ... ExtractVideoFrameAtMs(...); ... }
        if (method == "cancelScreenRecording") {
          bool restore_window = get_bool("restoreWindow", true);
          StopWinRecordingSession(true, std::move(result), restore_window);
          return;
        }

        if (method == "extractVideoFrame") {
          std::string video_path = get_str("videoPath");
          std::string target_path = get_str("targetPath");
          int64_t ts_ms = get_int64("timestampMs", 0);
          if (video_path.empty() || target_path.empty()) {
            result->Success(EncodableValue());
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          std::thread([video_path, target_path, ts_ms, shared_res]() {
            HRESULT co_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            bool did_init = (co_hr == S_OK || co_hr == S_FALSE);
            bool ok = ExtractVideoFrameAtMs(Utf8ToWide(video_path), ts_ms,
                                            Utf8ToWide(target_path));
            if (did_init) ::CoUninitialize();
            PostToPlatformThread([shared_res, ok, target_path]() {
              if (!shared_res) return;
              if (ok) {
                shared_res->Success(EncodableValue(target_path));
              } else {
                shared_res->Success(EncodableValue());
              }
            });
          }).detach();
          return;
        }

        if (method == "trimVideo") {
          // Gene - Nov, 13, 2026: Replaced CopyFileW placeholder with real Media Foundation segment transcoder, offloaded onto background thread with explicit COM/MF initialization.
          // Old implementation:
          // std::string video_path = get_str("videoPath");
          // std::string target_path = get_str("targetPath");
          // int64_t start_ms = std::max<int64_t>(0, get_int64("startMs", 0));
          // int64_t end_ms = get_int64("endMs", 0);
          // if (end_ms <= start_ms) {
          //   end_ms = QueryVideoDurationMs(Utf8ToWide(video_path));
          // }
          // int64_t out_dur = 0;
          // if (!video_path.empty() && !target_path.empty() &&
          //     end_ms > start_ms &&
          //     TranscodeVideoSegments(Utf8ToWide(video_path),
          //                            Utf8ToWide(target_path),
          //                            {{start_ms, end_ms}}, &out_dur)) {
          //   result->Success(EncodableValue(target_path));
          // } else {
          //   result->Success(EncodableValue());
          // }
          std::string video_path = get_str("videoPath");
          std::string target_path = get_str("targetPath");
          int64_t start_ms = std::max<int64_t>(0, get_int64("startMs", 0));
          int64_t end_ms = get_int64("endMs", 0);
          if (video_path.empty() || target_path.empty()) {
            result->Success(EncodableValue());
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          std::thread([shared_res, video_path, target_path, start_ms,
                       end_ms]() {
            HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
            ::MFStartup(MF_VERSION);
            std::wstring wide_src = Utf8ToWide(video_path);
            int64_t eff_end = end_ms;
            if (eff_end <= start_ms) {
              eff_end = QueryVideoDurationMs(wide_src);
            }
            int64_t out_dur = 0;
            bool ok = (eff_end > start_ms) &&
                      TranscodeVideoSegments(wide_src, Utf8ToWide(target_path),
                                             {{start_ms, eff_end}}, &out_dur);
            ::MFShutdown();
            if (did_com) ::CoUninitialize();
            PostToPlatformThread([shared_res, ok, target_path]() {
              if (!shared_res) return;
              if (ok) {
                shared_res->Success(EncodableValue(target_path));
              } else {
                shared_res->Success(EncodableValue());
              }
            });
          }).detach();
          return;
        }

        // Gene - Nov, 13, 2026: Added cutVideo and native PixelBufferTexture video player handlers.
        if (method == "cutVideo") {
          // Gene - Nov, 13, 2026: Offload cutVideo transcoding to background thread with explicit COM/MF init so UI thread never freezes.
          // Old implementation:
          // std::string video_path = get_str("videoPath");
          // std::string target_path = get_str("targetPath");
          // int64_t cut_start = std::max<int64_t>(0, get_int64("cutStartMs", 0));
          // int64_t cut_end = std::max<int64_t>(cut_start, get_int64("cutEndMs", 0));
          // std::wstring wide_src = Utf8ToWide(video_path);
          // int64_t total_ms = QueryVideoDurationMs(wide_src);
          // std::vector<std::pair<int64_t, int64_t>> keep_segments;
          // if (cut_start > 50) {
          //   keep_segments.push_back({0, cut_start});
          // }
          // if (total_ms > cut_end + 50) {
          //   keep_segments.push_back({cut_end, total_ms});
          // }
          // int64_t out_dur = 0;
          // if (!video_path.empty() && !target_path.empty() &&
          //     !keep_segments.empty() &&
          //     TranscodeVideoSegments(wide_src, Utf8ToWide(target_path),
          //                            keep_segments, &out_dur)) {
          //   EncodableMap res;
          //   res[EncodableValue("filePath")] = EncodableValue(target_path);
          //   res[EncodableValue("durationMs")] = EncodableValue(out_dur);
          //   result->Success(EncodableValue(res));
          // } else {
          //   result->Success(EncodableValue());
          // }
          std::string video_path = get_str("videoPath");
          std::string target_path = get_str("targetPath");
          int64_t cut_start = std::max<int64_t>(0, get_int64("cutStartMs", 0));
          int64_t cut_end = std::max<int64_t>(cut_start, get_int64("cutEndMs", 0));
          if (video_path.empty() || target_path.empty()) {
            result->Success(EncodableValue());
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          std::thread([shared_res, video_path, target_path, cut_start,
                       cut_end]() {
            HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
            bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
            ::MFStartup(MF_VERSION);
            std::wstring wide_src = Utf8ToWide(video_path);
            int64_t total_ms = QueryVideoDurationMs(wide_src);
            std::vector<std::pair<int64_t, int64_t>> keep_segments;
            if (cut_start > 50) {
              keep_segments.push_back({0, cut_start});
            }
            if (total_ms > cut_end + 50) {
              keep_segments.push_back({cut_end, total_ms});
            }
            int64_t out_dur = 0;
            bool ok = !keep_segments.empty() &&
                      TranscodeVideoSegments(wide_src, Utf8ToWide(target_path),
                                             keep_segments, &out_dur);
            ::MFShutdown();
            if (did_com) ::CoUninitialize();
            PostToPlatformThread([shared_res, ok, target_path, out_dur]() {
              if (!shared_res) return;
              if (ok) {
                EncodableMap res;
                res[EncodableValue("filePath")] = EncodableValue(target_path);
                res[EncodableValue("durationMs")] = EncodableValue(out_dur);
                shared_res->Success(EncodableValue(res));
              } else {
                shared_res->Success(EncodableValue());
              }
            });
          }).detach();
          return;
        }

        // Gene - Nov, 13, 2026: Added native WIC + Media Foundation animated GIF export offloaded to worker thread.
        if (method == "exportVideoAsGif") {
          std::string video_path = get_str("videoPath");
          std::string target_path = get_str("targetPath");
          int64_t start_ms = std::max<int64_t>(0, get_int64("startMs", 0));
          int64_t end_ms = get_int64("endMs", 0);
          int fps = static_cast<int>(
              std::clamp<int64_t>(get_int64("fps", 15), 5, 30));
          int max_width = static_cast<int>(
              std::max<int64_t>(160, get_int64("maxWidth", 720)));
          if (video_path.empty() || target_path.empty()) {
            result->Success(EncodableValue());
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          std::thread([shared_res, video_path, target_path, start_ms, end_ms,
                       fps, max_width]() {
            bool ok = ExportVideoAsGifWic(
                Utf8ToWide(video_path), Utf8ToWide(target_path), start_ms,
                end_ms, fps, max_width);
            PostToPlatformThread([shared_res, ok, target_path]() {
              if (!shared_res) return;
              if (ok) {
                shared_res->Success(EncodableValue(target_path));
              } else {
                shared_res->Success(EncodableValue());
              }
            });
          }).detach();
          return;
        }

        // Gene - Dec, 26, 2026: wire Phase 3A Studio MP4/GIF export and cancellation handlers
        if (method == "exportStudioVideo" || method == "exportStudioGif") {
          StudioExportRecipe recipe;
          if (!ParseStudioExportRecipe(args, &recipe)) {
            result->Success(EncodableValue());
            return;
          }
          StartStudioExportSession(recipe, method == "exportStudioGif",
                                   std::move(result));
          return;
        }

        if (method == "cancelStudioExport") {
          CancelActiveStudioExport();
          result->Success(EncodableValue());
          return;
        }

        // Gene - Dec, 26, 2026: route video player lifecycle and controls through win_video_player.h
        // if (method == "createVideoPlayer") {
        //   RecordCrashBreadcrumb("createVideoPlayer:enter");
        //   ...
        //   WinVideoTexturePlayer::CreateAsync(...);
        //   return;
        // }
        // if (method == "playVideo") { ... }
        // if (method == "pauseVideo") { ... }
        // if (method == "seekVideo") { ... }
        // if (method == "setVideoVolume") { ... }
        // if (method == "setVideoMuted") { ... }
        // if (method == "setVideoSpeed") { ... }
        // if (method == "disposeVideoPlayer") { ... }
        if (method == "createVideoPlayer") {
          RecordCrashBreadcrumb("createVideoPlayer:enter");
          std::string video_path = get_str("videoPath");
          CreateWinVideoPlayerAsync(Utf8ToWide(video_path), std::move(result));
          return;
        }

        if (method == "playVideo") {
          PlayWinVideoPlayer(get_int64("textureId", -1));
          result->Success(EncodableValue());
          return;
        }

        if (method == "pauseVideo") {
          PauseWinVideoPlayer(get_int64("textureId", -1));
          result->Success(EncodableValue());
          return;
        }

        if (method == "seekVideo") {
          SeekWinVideoPlayer(get_int64("textureId", -1),
                             get_int64("positionMs", 0));
          result->Success(EncodableValue());
          return;
        }

        if (method == "setVideoVolume") {
          SetWinVideoPlayerVolume(get_int64("textureId", -1),
                                  static_cast<float>(get_double("volume", 1.0)));
          result->Success(EncodableValue());
          return;
        }

        if (method == "setVideoMuted") {
          SetWinVideoPlayerMuted(get_int64("textureId", -1),
                                 get_bool("muted", false));
          result->Success(EncodableValue());
          return;
        }

        if (method == "setVideoSpeed") {
          SetWinVideoPlayerSpeed(get_int64("textureId", -1),
                                 static_cast<float>(get_double("speed", 1.0)));
          result->Success(EncodableValue());
          return;
        }

        if (method == "disposeVideoPlayer") {
          RecordCrashBreadcrumb("disposeVideoPlayer:enter");
          DisposeWinVideoPlayer(get_int64("textureId", -1), std::move(result));
          return;
        }

        if (method == "releaseVideoPlayersForPath") {
          std::string file_path = get_str("filePath");
          if (file_path.empty()) {
            result->Success(EncodableValue(false));
            return;
          }
          PlatformSafeResult shared_res(std::move(result));
          ReleaseVideoPlayersForPath(Utf8ToWide(file_path), [shared_res]() {
            if (shared_res) shared_res->Success(EncodableValue(true));
          });
          return;
        }

        // Gene - Dec, 20, 2026: floating always-on-top pin window handlers
        if (method == "pinImage") {
          const auto* args_map =
              std::get_if<EncodableMap>(call.arguments());
          if (!args_map) {
            result->Success(EncodableValue());
            return;
          }
          const auto bytes_it = args_map->find(EncodableValue("bytes"));
          if (bytes_it == args_map->end()) {
            result->Success(EncodableValue());
            return;
          }
          const auto* vec =
              std::get_if<std::vector<uint8_t>>(&bytes_it->second);
          if (!vec || vec->empty()) {
            result->Success(EncodableValue());
            return;
          }
          const std::string title = get_str("title");
          const std::string pin_id = CreateFloatingPinWindow(*vec, title);
          if (pin_id.empty()) {
            result->Success(EncodableValue());
          } else {
            result->Success(EncodableValue(pin_id));
          }
          return;
        }

        if (method == "closeAllPins") {
          result->Success(EncodableValue(CloseAllFloatingPinWindows()));
          return;
        }

        // Gene - Dec, 26, 2026: quick-access floating overlay MethodChannel handlers
        if (method == "showQuickAccessOverlay") {
          std::string id = get_str("id");
          std::string image_path = get_str("imagePath");
          if (id.empty() || image_path.empty() || !g_quick_access_manager) {
            result->Success(EncodableValue(false));
            return;
          }
          std::string title = get_str("title");
          if (title.empty()) title = "SnipSnap Capture";
          QuickAccessCardSpec spec;
          spec.id = id;
          spec.image_path = Utf8ToWide(image_path);
          spec.title = Utf8ToWide(title);
          spec.initial_badge = Utf8ToWide(get_str("initialBadge"));
          spec.is_dark = get_bool("isDark", false);
          spec.auto_dismiss_seconds =
              static_cast<int>(get_int64("autoDismissSeconds", 8));
          spec.max_visible_cards =
              static_cast<int>(get_int64("maxVisibleCards", 3));
          bool shown = g_quick_access_manager->ShowCard(spec);
          result->Success(EncodableValue(shown));
          return;
        }

        if (method == "dismissQuickAccessOverlay") {
          std::string id = get_str("id");
          if (g_quick_access_manager && !id.empty()) {
            g_quick_access_manager->DismissCard(id, false);
          }
          result->Success(EncodableValue());
          return;
        }

        if (method == "dismissAllQuickAccessOverlays") {
          if (g_quick_access_manager) {
            g_quick_access_manager->DismissAll(false);
          }
          result->Success(EncodableValue());
          return;
        }

        if (method == "showQuickAccessFeedback") {
          std::string id = get_str("id");
          std::string message = get_str("message");
          if (g_quick_access_manager && !id.empty() && !message.empty()) {
            g_quick_access_manager->ShowFeedback(id, Utf8ToWide(message));
          }
          result->Success(EncodableValue());
          return;
        }

        result->NotImplemented();
      });
}

// Gene - Nov, 13, 2026: Dispose active video texture players, HUD window, and registrar pointers on shutdown.
// Old implementation:
// void ShutdownCaptureHandler() {
//   CloseInteractiveOverlay();
//   if (g_recorder.active.load()) {
//     g_recorder.cancelled.store(true);
//     g_recorder.active.store(false);
//     if (g_recorder.worker.joinable()) {
//       g_recorder.worker.join();
//     }
//   }
//   auto gate = Gate();
//   if (!gate) return;
//   std::lock_guard<std::mutex> lock(gate->mutex);
//   gate->engine = nullptr;
//   gate->channel.reset();
// }
// Gene - Nov, 24, 2026: Handle native Win32 hotkeys, tray menu/restore, close-to-tray SC_CLOSE, shutdown notifications, and single-instance reactivation; clean up hotkeys, tray icon, and DXGI cache in ShutdownCaptureHandler.
// Old implementation:
// void ShutdownCaptureHandler() {
//   ...
//   auto gate = Gate();
//   if (!gate) return;
//   std::lock_guard<std::mutex> lock(gate->mutex);
//   gate->engine = nullptr;
//   gate->registrar = nullptr;
//   gate->texture_registrar = nullptr;
//   gate->channel.reset();
// }
bool HandleCaptureWindowMessage(HWND hwnd, UINT message, WPARAM wparam,
                                LPARAM lparam, LRESULT* out_result) {
  if (g_show_window_msg != 0 && message == g_show_window_msg) {
    SetMainWindowVisible(true);
    if (out_result) *out_result = 0;
    return true;
  }

  switch (message) {
    case WM_HOTKEY: {
      std::string action;
      {
        std::lock_guard<std::mutex> lock(g_hotkey_mutex);
        auto it = g_native_hotkeys.find(static_cast<int>(wparam));
        if (it != g_native_hotkeys.end()) {
          action = it->second.action;
        }
      }
      if (!action.empty()) {
        // Gene - Dec, 26, 2026: use helper from win_screen_recorder.h instead of direct g_recorder access
        // if (!g_overlay_active.load() && !g_recorder.active.load()) {
        if (!g_overlay_active.load() && !IsWinRecordingActive()) {
          // Gene - Dec, 01, 2026: Record hotkey precapture breadcrumb.
          RecordCrashBreadcrumb("WM_HOTKEY:precapture");
          CapturePrecaptureForAction(action);
        }
        EncodableMap args;
        args[EncodableValue("action")] = EncodableValue(action);
        // Gene - Dec, 01, 2026: Record hotkey Dart dispatch breadcrumb.
        RecordCrashBreadcrumb("WM_HOTKEY:dispatch");
        InvokeDartMethod("onGlobalHotKey", EncodableValue(args));
        if (out_result) *out_result = 0;
        return true;
      }
      break;
    }

    case WM_SYSCOMMAND: {
      if ((wparam & 0xFFF0) == SC_CLOSE && g_close_to_tray.load() &&
          !g_force_quit.load() && g_tray_registered) {
        ::ShowWindow(hwnd, SW_HIDE);
        if (out_result) *out_result = 0;
        return true;
      }
      break;
    }

    case WM_QUERYENDSESSION:
    case WM_ENDSESSION:
      g_force_quit.store(true);
      break;

    case WM_CLOSE:
      // Gene - Dec, 02, 2026: Honor close-to-tray on taskbar WM_CLOSE just like titlebar SC_CLOSE unless force-quit (tray Quit / OS shutdown) was requested.
      // Old implementation:
      // RemoveTrayIcon();
      // break;
      if (g_close_to_tray.load() && !g_force_quit.load() && g_tray_registered) {
        ::ShowWindow(hwnd, SW_HIDE);
        if (out_result) *out_result = 0;
        return true;
      }
      RemoveTrayIcon();
      break;

    case kMsgTrayIcon: {
      UINT tray_ev = LOWORD(lparam);
      if (tray_ev == WM_LBUTTONUP || tray_ev == WM_LBUTTONDBLCLK) {
        SetMainWindowVisible(true);
      } else if (tray_ev == WM_RBUTTONUP || tray_ev == WM_CONTEXTMENU) {
        ShowTrayContextMenu(hwnd);
      }
      if (out_result) *out_result = 0;
      return true;
    }

    default:
      break;
  }
  return false;
}

void ShutdownCaptureHandler() {
  // Gene - Dec, 01, 2026: Record shutdown breadcrumb.
  RecordCrashBreadcrumb("ShutdownCaptureHandler:enter");
  DestroyAllVideoPlayers();
  CloseInteractiveOverlay();
  // Gene - Dec, 20, 2026: destroy any open floating pin windows on shutdown
  CloseAllFloatingPinWindows();
  // Gene - Dec, 26, 2026: dismiss open quick-access overlay cards on shutdown
  if (g_quick_access_manager) {
    g_quick_access_manager->DismissAll(false);
    g_quick_access_manager.reset();
  }
  // Gene - Nov, 20, 2026: Tear down active Windows scrolling capture engine before engine destruction.
  if (g_scrolling_engine) {
    g_scrolling_engine->Cancel();
    g_scrolling_engine.reset();
  }
  // Gene - Dec, 26, 2026: cancel and join any running VideoStudioExporter before tearing down platform queue
  CancelActiveStudioExport();
  if (g_studio_export_thread.joinable()) {
    g_studio_export_thread.join();
  }
  // Gene - Dec, 26, 2026: tear down screen recorder and webcam session via win_screen_recorder.h
  // if (g_recorder.active.load() || g_recorder.stopping.load()) {
  //   g_recorder.cancelled.store(true);
  //   g_recorder.active.store(false);
  //   g_recorder.countdown_remaining.store(0);
  // }
  // {
  //   std::lock_guard<std::mutex> lock(g_recorder.join_mutex);
  //   if (g_recorder.worker.joinable()) {
  //     g_recorder.worker.join();
  //   }
  //   if (g_recorder.webcam_recorder) {
  //     g_recorder.webcam_recorder->Stop(true);
  //     g_recorder.webcam_recorder.reset();
  //   }
  //   CloseRecordingHudWindow();
  // }
  ShutdownWinRecordingSession();
  UnregisterAllNativeHotKeys();
  RemoveTrayIcon();
  ResetDxgiCapture();
  g_main_hwnd = nullptr;

  // Gene - Dec, 2, 2026: stop the Win32 platform task queue before draining pending results and clearing EngineGate
  ShutdownPlatformTaskQueue();

  // Gene - Dec, 02, 2026: Drain all tracked pending MethodResult objects on the platform thread before tearing down EngineGate.
  DrainAllPendingResults();

  auto gate = Gate();
  if (!gate) return;
  std::lock_guard<std::mutex> lock(gate->mutex);
  gate->engine = nullptr;
  gate->registrar = nullptr;
  gate->texture_registrar = nullptr;
  gate->channel.reset();
}
