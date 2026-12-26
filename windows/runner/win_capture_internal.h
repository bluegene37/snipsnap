// Gene - Dec, 26, 2026: shared internal declarations for Windows capture units
#pragma once

#include <windows.h>

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/method_result.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/texture_registrar.h>

#include "capture_handler.h"
#include "dxgi_capture.h"
#include "quick_access_overlay.h"
#include "scrolling_capture_engine.h"

namespace snipsnap_win {

using EncodableValue = flutter::EncodableValue;
using EncodableMap = flutter::EncodableMap;
using EncodableList = flutter::EncodableList;
using CaptureMethodResult = flutter::MethodResult<EncodableValue>;

inline constexpr DWORD kDwmwaUseImmersiveDarkMode = 20;
inline constexpr DWORD kDwmwaUseImmersiveDarkModeLegacy = 19;
inline constexpr char kChannelName[] = "snipsnap/capture";

inline constexpr UINT kMsgTrayIcon = WM_APP + 201;
inline constexpr UINT kTrayIconId = 1;
inline constexpr UINT kTrayCmdOpen = 4001;
inline constexpr UINT kTrayCmdArea = 4002;
inline constexpr UINT kTrayCmdFull = 4003;
inline constexpr UINT kTrayCmdScroll = 4004;
inline constexpr UINT kTrayCmdRecord = 4005;
inline constexpr UINT kTrayCmdToggleTray = 4006;
inline constexpr UINT kTrayCmdQuit = 4007;
inline constexpr UINT kTrayCmdRepeatLast = 4008;

inline constexpr UINT kMsgRunPlatformTasks = WM_APP + 215;

struct EngineGate {
  std::mutex mutex;
  flutter::FlutterEngine* engine = nullptr;
  flutter::PluginRegistrarWindows* registrar = nullptr;
  flutter::TextureRegistrar* texture_registrar = nullptr;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel;
};

struct NativeHotKeyEntry {
  int id = 0;
  std::string action;
  UINT vk = 0;
  UINT mods = 0;
};

uint64_t TrackPendingResult(std::unique_ptr<CaptureMethodResult> res);
std::unique_ptr<CaptureMethodResult> TakePendingResult(uint64_t id);
void DrainAllPendingResults();

struct PlatformSafeResult {
  uint64_t id = 0;

  PlatformSafeResult() = default;
  PlatformSafeResult(std::nullptr_t) : id(0) {}
  explicit PlatformSafeResult(std::unique_ptr<CaptureMethodResult> res)
      : id(TrackPendingResult(std::move(res))) {}

  explicit operator bool() const { return id != 0; }
  const PlatformSafeResult* operator->() const { return this; }

  void Success(const EncodableValue& value = EncodableValue()) const {
    if (auto r = TakePendingResult(id)) {
      r->Success(value);
    }
  }

  void Error(const std::string& code, const std::string& message) const {
    if (auto r = TakePendingResult(id)) {
      r->Error(code, message);
    }
  }
};

std::shared_ptr<EngineGate>& Gate();

extern std::unique_ptr<ScrollingCaptureEngine> g_scrolling_engine;
extern std::unique_ptr<QuickAccessOverlayManager> g_quick_access_manager;
extern HWND g_main_hwnd;
extern bool g_tray_registered;
extern UINT g_show_window_msg;
extern std::atomic<bool> g_close_to_tray;
extern std::atomic<bool> g_force_quit;
extern std::atomic<bool> g_overlay_active;

extern std::mutex g_hotkey_mutex;
extern std::map<int, NativeHotKeyEntry> g_native_hotkeys;
extern int g_next_hotkey_id;

extern std::mutex g_audio_cache_mutex;
extern std::vector<std::pair<std::string, std::string>> g_cached_audio_devices;
extern std::string g_cached_default_audio_id;
extern std::atomic<bool> g_audio_refresh_in_flight;

std::wstring Utf8ToWide(const std::string& utf8);
std::string WideToUtf8(const std::wstring& wide);
std::string UriEncodeUtf8(const std::string& input);

void InitPlatformTaskQueue();
void ShutdownPlatformTaskQueue();

void InvokeDartMethod(const std::string& method, const EncodableValue& args);
void NotifyTextureFrameAvailable(int64_t tid);

HWND FindMainAppHwnd();
void ForceForegroundWindow(HWND hwnd);
void SetMainWindowVisible(bool visible);
void SetMainWindowDarkMode(bool dark_mode);
std::string GetKnownDesktopPathUtf8();

void InstallTrayIcon(HWND hwnd);
void RemoveTrayIcon();
void TriggerTrayAction(const std::string& action);
void ShowTrayContextMenu(HWND hwnd);

void UnregisterAllNativeHotKeys();
EncodableList RegisterNativeHotKeys(const EncodableList& entries);

void CapturePrecaptureForAction(const std::string& action);
bool ConsumePrecaptureMonitors(std::vector<CapturedMonitorFrame>* out_mons);
bool ConsumePrecaptureSingleMonitor(HMONITOR* out_hmon, RECT* out_rect,
                                    std::vector<uint8_t>* out_bgra);

EncodableList BuildAudioDeviceListFromCache();
void EnumerateWindowsAudioDevicesWorker(PlatformSafeResult opt_result,
                                        bool invalidate_overlay);

bool EncodeBgraToPngBytes(const uint8_t* bgra_pixels, int width, int height,
                          int stride, std::vector<uint8_t>* out_png);
bool SaveBgraToPngFile(const uint8_t* bgra_pixels, int width, int height,
                       int stride, const std::wstring& path);
bool DecodeImageBytesToBgra(const uint8_t* bytes, size_t size,
                            std::vector<uint8_t>* out_bgra, int* out_width,
                            int* out_height);

bool CopyPngBytesToWin32Clipboard(const uint8_t* png_bytes, size_t png_size);
bool PasteWin32ClipboardToPngFile(const std::wstring& target_path);
bool CopyFileToWin32Clipboard(const std::wstring& file_path);

void InvalidateActiveOverlayWindows();

}  // namespace snipsnap_win
