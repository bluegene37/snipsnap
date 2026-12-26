// Gene - Dec, 26, 2026: extracted Windows platform queue, tray, hotkeys, precapture, audio enum, WIC PNG, and clipboard helpers from capture_handler.cpp
#include "win_capture_internal.h"

#include <windows.h>
#include <dwmapi.h>
#include <knownfolders.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wincodec.h>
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
#include <atomic>
#include <chrono>
#include <climits>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "crash_reporter.h"
#include "dxgi_capture.h"
#include "resource.h"
#include "snipsnap_core.h"

#ifndef MOD_NOREPEAT
#define MOD_NOREPEAT 0x4000
#endif
#ifndef CF_DIBV5
#define CF_DIBV5 17
#endif

namespace snipsnap_win {

using Microsoft::WRL::ComPtr;

std::unique_ptr<ScrollingCaptureEngine> g_scrolling_engine;
std::unique_ptr<QuickAccessOverlayManager> g_quick_access_manager;

HWND g_main_hwnd = nullptr;
bool g_tray_registered = false;
UINT g_show_window_msg = 0;
std::atomic<bool> g_close_to_tray{true};
std::atomic<bool> g_force_quit{false};
std::atomic<bool> g_overlay_active{false};

std::mutex g_hotkey_mutex;
std::map<int, NativeHotKeyEntry> g_native_hotkeys;
int g_next_hotkey_id = 1000;

std::mutex g_audio_cache_mutex;
std::vector<std::pair<std::string, std::string>> g_cached_audio_devices;
std::string g_cached_default_audio_id;
std::atomic<bool> g_audio_refresh_in_flight{false};

namespace {

struct PrecaptureSnapshot {
  bool valid = false;
  std::chrono::steady_clock::time_point captured_at{};
  bool is_single_monitor = false;
  HMONITOR single_hmon = nullptr;
  RECT single_rect = {0, 0, 0, 0};
  std::vector<uint8_t> single_bgra;
  std::vector<CapturedMonitorFrame> monitors;
};
std::mutex g_precapture_mutex;
PrecaptureSnapshot g_precapture;

constexpr wchar_t kPlatformTaskWndClass[] = L"SnipSnapPlatformTaskWindow";

// Gene - Dec, 02, 2026: Platform-owned pending MethodResult registry (drained on the platform thread in ShutdownCaptureHandler) so detached worker threads never destroy Flutter MethodResult objects off-thread or after engine teardown, plus EngineGate-guarded MarkTextureFrameAvailable.
std::mutex g_pending_results_mutex;
std::map<uint64_t, std::unique_ptr<CaptureMethodResult>> g_pending_results;
std::atomic<uint64_t> g_next_pending_result_id{1};

bool OpenClipboardWithRetry(HWND owner) {
  HWND hwnd = (owner && ::IsWindow(owner)) ? owner : FindMainAppHwnd();
  for (int attempt = 0; attempt < 8; ++attempt) {
    if (::OpenClipboard(hwnd)) {
      return true;
    }
    ::Sleep(10);
  }
  return ::OpenClipboard(nullptr) == TRUE;
}

struct ClipboardGuard {
  bool opened = false;
  explicit ClipboardGuard(HWND owner) : opened(OpenClipboardWithRetry(owner)) {}
  ~ClipboardGuard() {
    if (opened) {
      ::CloseClipboard();
      opened = false;
    }
  }
  ClipboardGuard(const ClipboardGuard&) = delete;
  ClipboardGuard& operator=(const ClipboardGuard&) = delete;
};

}  // namespace

struct PlatformTaskQueue {
  std::mutex mutex;
  std::deque<std::function<void()>> tasks;
  HWND hwnd = nullptr;
  bool wakeup_posted = false;
  bool active = false;
};

// Keep the queue heap-allocated so detached worker threads cannot use a torn-down mutex at exit.
PlatformTaskQueue& TaskQueue() {
  static auto* const kQueue = new PlatformTaskQueue();
  return *kQueue;
}

void DrainPlatformTaskQueue() {
  auto& q = TaskQueue();
  std::deque<std::function<void()>> batch;
  {
    std::lock_guard<std::mutex> lock(q.mutex);
    if (!q.active) {
      q.tasks.clear();
      q.wakeup_posted = false;
      return;
    }
    q.wakeup_posted = false;
    if (q.tasks.empty()) return;
    batch.swap(q.tasks);
  }
  for (auto& task : batch) {
    {
      std::lock_guard<std::mutex> lock(q.mutex);
      if (!q.active) break;
    }
    if (task) {
      task();
    }
  }
}

LRESULT CALLBACK PlatformTaskWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                       LPARAM lparam) {
  if (msg == kMsgRunPlatformTasks) {
    DrainPlatformTaskQueue();
    return 0;
  }
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

void InitPlatformTaskQueue() {
  HINSTANCE hinst = ::GetModuleHandleW(nullptr);
  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.lpfnWndProc = PlatformTaskWndProc;
  wc.hInstance = hinst;
  wc.lpszClassName = kPlatformTaskWndClass;
  if (!::RegisterClassExW(&wc) &&
      ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    RecordCrashBreadcrumb("InitPlatformTaskQueue:reg_failed");
  }
  HWND hwnd = ::CreateWindowExW(0, kPlatformTaskWndClass, L"", 0, 0, 0, 0, 0,
                                HWND_MESSAGE, nullptr, hinst, nullptr);
  if (!hwnd) {
    RecordCrashBreadcrumb("InitPlatformTaskQueue:failed");
  }
  HWND old_hwnd = nullptr;
  {
    auto& q = TaskQueue();
    std::lock_guard<std::mutex> lock(q.mutex);
    old_hwnd = q.hwnd;
    q.hwnd = hwnd;
    q.wakeup_posted = false;
    q.active = (hwnd != nullptr);
  }
  if (old_hwnd) {
    ::DestroyWindow(old_hwnd);
  }
}

void ShutdownPlatformTaskQueue() {
  HWND old_hwnd = nullptr;
  std::deque<std::function<void()>> pending;
  {
    auto& q = TaskQueue();
    std::lock_guard<std::mutex> lock(q.mutex);
    q.active = false;
    q.wakeup_posted = false;
    old_hwnd = q.hwnd;
    q.hwnd = nullptr;
    pending.swap(q.tasks);
  }
  if (old_hwnd) {
    ::DestroyWindow(old_hwnd);
  }
  pending.clear();
}

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int count = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                    static_cast<int>(utf8.size()), nullptr, 0);
  if (count <= 0) return std::wstring();
  std::wstring wide(static_cast<size_t>(count), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        wide.data(), count);
  return wide;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  int count = ::WideCharToMultiByte(CP_UTF8, 0, wide.data(),
                                    static_cast<int>(wide.size()), nullptr, 0,
                                    nullptr, nullptr);
  if (count <= 0) return std::string();
  std::string utf8(static_cast<size_t>(count), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                        utf8.data(), count, nullptr, nullptr);
  return utf8;
}

std::shared_ptr<EngineGate>& Gate() {
  static std::shared_ptr<EngineGate> gate;
  return gate;
}

std::string UriEncodeUtf8(const std::string& input) {
  static constexpr char kHex[] = "0123456789ABCDEF";
  std::string out;
  out.reserve(input.size() * 3);
  for (unsigned char c : input) {
    bool is_unreserved = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') ||
                         (c >= '0' && c <= '9') || c == '-' || c == '_' ||
                         c == '.' || c == '~';
    if (is_unreserved) {
      out.push_back(static_cast<char>(c));
    } else {
      out.push_back('%');
      out.push_back(kHex[(c >> 4) & 0x0F]);
      out.push_back(kHex[c & 0x0F]);
    }
  }
  return out;
}

uint64_t TrackPendingResult(std::unique_ptr<CaptureMethodResult> res) {
  if (!res) return 0;
  uint64_t id = g_next_pending_result_id.fetch_add(1, std::memory_order_relaxed);
  std::lock_guard<std::mutex> lock(g_pending_results_mutex);
  g_pending_results.emplace(id, std::move(res));
  return id;
}

std::unique_ptr<CaptureMethodResult> TakePendingResult(uint64_t id) {
  if (id == 0) return nullptr;
  std::lock_guard<std::mutex> lock(g_pending_results_mutex);
  auto it = g_pending_results.find(id);
  if (it == g_pending_results.end()) return nullptr;
  auto res = std::move(it->second);
  g_pending_results.erase(it);
  return res;
}

void DrainAllPendingResults() {
  std::map<uint64_t, std::unique_ptr<CaptureMethodResult>> pending;
  {
    std::lock_guard<std::mutex> lock(g_pending_results_mutex);
    pending.swap(g_pending_results);
  }
  pending.clear();
}

void NotifyTextureFrameAvailable(int64_t tid) {
  if (tid < 0) return;
  auto gate = Gate();
  if (!gate) return;
  std::lock_guard<std::mutex> lock(gate->mutex);
  if (gate->texture_registrar) {
    gate->texture_registrar->MarkTextureFrameAvailable(tid);
  }
}

// Gene - Dec, 01, 2026: Ensure FindMainAppHwnd rejects child FLUTTERVIEW HWNDs and always resolves the top-level Win32 window; record breadcrumbs in SetMainWindowVisible.
HWND FindMainAppHwnd() {
  if (g_main_hwnd && ::IsWindow(g_main_hwnd)) {
    HWND root = ::GetAncestor(g_main_hwnd, GA_ROOT);
    if (root && ::IsWindow(root) &&
        (::GetWindowLongPtrW(root, GWL_STYLE) & WS_CHILD) == 0) {
      g_main_hwnd = root;
      return g_main_hwnd;
    }
    g_main_hwnd = nullptr;
  }
  auto gate = Gate();
  if (gate) {
    std::lock_guard<std::mutex> lock(gate->mutex);
    if (gate->registrar && gate->registrar->GetView()) {
      HWND view_hwnd = gate->registrar->GetView()->GetNativeWindow();
      if (view_hwnd && ::IsWindow(view_hwnd)) {
        HWND root = ::GetAncestor(view_hwnd, GA_ROOT);
        if (root && root != view_hwnd &&
            (::GetWindowLongPtrW(root, GWL_STYLE) & WS_CHILD) == 0) {
          g_main_hwnd = root;
          return g_main_hwnd;
        }
      }
    }
  }
  g_main_hwnd = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", nullptr);
  return g_main_hwnd;
}

void ForceForegroundWindow(HWND hwnd) {
  if (!hwnd || !::IsWindow(hwnd)) return;
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else if (!::IsWindowVisible(hwnd)) {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  HWND fg = ::GetForegroundWindow();
  if (fg != hwnd) {
    DWORD fg_tid = fg ? ::GetWindowThreadProcessId(fg, nullptr) : 0;
    DWORD cur_tid = ::GetCurrentThreadId();
    bool attached = (fg_tid != 0 && fg_tid != cur_tid)
                        ? (::AttachThreadInput(cur_tid, fg_tid, TRUE) == TRUE)
                        : false;
    ::BringWindowToTop(hwnd);
    ::SetForegroundWindow(hwnd);
    ::SetFocus(hwnd);
    if (attached) {
      ::AttachThreadInput(cur_tid, fg_tid, FALSE);
    }
  }
}

void SetMainWindowVisible(bool visible) {
  RecordCrashBreadcrumb(visible ? "SetMainWindowVisible:show"
                                : "SetMainWindowVisible:hide");
  HWND hwnd = FindMainAppHwnd();
  if (!hwnd || !::IsWindow(hwnd)) return;
  if (visible) {
    ForceForegroundWindow(hwnd);
  } else {
    ::ShowWindow(hwnd, SW_HIDE);
  }
}

void SetMainWindowDarkMode(bool dark_mode) {
  HWND hwnd = FindMainAppHwnd();
  if (!hwnd || !::IsWindow(hwnd)) return;
  BOOL enable_dark = dark_mode ? TRUE : FALSE;
  // Gene - Nov, 24, 2026: Use constexpr DWM attribute values to prevent <dwmapi.h> enum/macro collisions on MSVC /W4 /WX.
  HRESULT hr = ::DwmSetWindowAttribute(hwnd, kDwmwaUseImmersiveDarkMode,
                                       &enable_dark, sizeof(enable_dark));
  if (FAILED(hr)) {
    ::DwmSetWindowAttribute(hwnd, kDwmwaUseImmersiveDarkModeLegacy,
                            &enable_dark, sizeof(enable_dark));
  }
}

std::string GetKnownDesktopPathUtf8() {
  PWSTR raw_path = nullptr;
  std::string out;
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_Desktop, 0, nullptr,
                                       &raw_path)) &&
      raw_path) {
    out = WideToUtf8(raw_path);
    ::CoTaskMemFree(raw_path);
  }
  return out;
}

void InstallTrayIcon(HWND hwnd) {
  if (g_tray_registered || !hwnd || !::IsWindow(hwnd)) return;
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = hwnd;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = kMsgTrayIcon;
  nid.hIcon = ::LoadIconW(::GetModuleHandleW(nullptr),
                          MAKEINTRESOURCEW(IDI_APP_ICON));
  wcscpy_s(nid.szTip, L"SnipSnap — Press shortcut to capture");
  if (::Shell_NotifyIconW(NIM_ADD, &nid)) {
    g_tray_registered = true;
  }
}

void RemoveTrayIcon() {
  if (!g_tray_registered) return;
  NOTIFYICONDATAW nid = {};
  nid.cbSize = sizeof(nid);
  nid.hWnd = g_main_hwnd;
  nid.uID = kTrayIconId;
  ::Shell_NotifyIconW(NIM_DELETE, &nid);
  g_tray_registered = false;
}

void TriggerTrayAction(const std::string& action) {
  EncodableMap args;
  args[EncodableValue("action")] = EncodableValue(action);
  InvokeDartMethod("onGlobalHotKey", EncodableValue(args));
}

// Gene - Dec, 26, 2026: add Repeat Last Region item to Win32 tray menu
void ShowTrayContextMenu(HWND hwnd) {
  HMENU menu = ::CreatePopupMenu();
  if (!menu) return;
  ::AppendMenuW(menu, MF_STRING, kTrayCmdOpen, L"Open SnipSnap");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kTrayCmdArea, L"Area Snip");
  ::AppendMenuW(menu, MF_STRING, kTrayCmdRepeatLast, L"Repeat Last Region");
  ::AppendMenuW(menu, MF_STRING, kTrayCmdFull, L"Full Screen Snip");
  ::AppendMenuW(menu, MF_STRING, kTrayCmdScroll, L"Panoramic Scroll");
  ::AppendMenuW(menu, MF_STRING, kTrayCmdRecord, L"Record Area");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  UINT tray_flags =
      MF_STRING | (g_close_to_tray.load() ? MF_CHECKED : MF_UNCHECKED);
  ::AppendMenuW(menu, tray_flags, kTrayCmdToggleTray,
                L"Keep in Tray on Close");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kTrayCmdQuit, L"Quit SnipSnap");

  POINT pt = {};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd);
  UINT cmd = static_cast<UINT>(
      ::TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY,
                       pt.x, pt.y, 0, hwnd, nullptr));
  ::PostMessageW(hwnd, WM_NULL, 0, 0);
  ::DestroyMenu(menu);

  switch (cmd) {
    case kTrayCmdOpen:
      SetMainWindowVisible(true);
      break;
    case kTrayCmdArea:
      TriggerTrayAction("interactiveSnip");
      break;
    case kTrayCmdRepeatLast:
      TriggerTrayAction("repeatLastRegion");
      break;
    case kTrayCmdFull:
      TriggerTrayAction("fullScreenSnip");
      break;
    case kTrayCmdScroll:
      TriggerTrayAction("scrollingSnip");
      break;
    case kTrayCmdRecord:
      TriggerTrayAction("recordArea");
      break;
    case kTrayCmdToggleTray:
      g_close_to_tray.store(!g_close_to_tray.load());
      break;
    case kTrayCmdQuit:
      g_force_quit.store(true);
      RemoveTrayIcon();
      ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
      break;
    default:
      break;
  }
}

void UnregisterAllNativeHotKeys() {
  std::lock_guard<std::mutex> lock(g_hotkey_mutex);
  HWND hwnd = FindMainAppHwnd();
  for (const auto& kv : g_native_hotkeys) {
    if (hwnd && ::IsWindow(hwnd)) {
      ::UnregisterHotKey(hwnd, kv.first);
    }
  }
  g_native_hotkeys.clear();
}

EncodableList RegisterNativeHotKeys(const EncodableList& entries) {
  UnregisterAllNativeHotKeys();
  EncodableList failed;
  HWND hwnd = FindMainAppHwnd();
  if (!hwnd || !::IsWindow(hwnd)) {
    for (const auto& item : entries) {
      const auto* m = std::get_if<EncodableMap>(&item);
      if (!m) continue;
      auto it = m->find(EncodableValue("action"));
      if (it != m->end()) {
        if (const auto* s = std::get_if<std::string>(&it->second)) {
          failed.push_back(EncodableValue(*s));
        }
      }
    }
    return failed;
  }

  std::lock_guard<std::mutex> lock(g_hotkey_mutex);
  for (const auto& item : entries) {
    const auto* m = std::get_if<EncodableMap>(&item);
    if (!m) continue;
    std::string action;
    int vk = 0;
    int mods = 0;
    auto it_act = m->find(EncodableValue("action"));
    if (it_act != m->end()) {
      if (const auto* s = std::get_if<std::string>(&it_act->second)) action = *s;
    }
    auto it_vk = m->find(EncodableValue("vk"));
    if (it_vk != m->end()) {
      if (const auto* v = std::get_if<int32_t>(&it_vk->second)) vk = *v;
    }
    auto it_mods = m->find(EncodableValue("modifiers"));
    if (it_mods != m->end()) {
      if (const auto* mv = std::get_if<int32_t>(&it_mods->second)) mods = *mv;
    }
    if (action.empty() || vk <= 0) {
      if (!action.empty()) failed.push_back(EncodableValue(action));
      continue;
    }
    int id = ++g_next_hotkey_id;
    UINT win_mods = static_cast<UINT>(mods) | MOD_NOREPEAT;
    if (::RegisterHotKey(hwnd, id, win_mods, static_cast<UINT>(vk))) {
      NativeHotKeyEntry entry;
      entry.id = id;
      entry.action = action;
      entry.vk = static_cast<UINT>(vk);
      entry.mods = static_cast<UINT>(mods);
      g_native_hotkeys[id] = std::move(entry);
    } else {
      failed.push_back(EncodableValue(action));
    }
  }
  return failed;
}

void CapturePrecaptureForAction(const std::string& action) {
  if (action == "interactiveSnip" || action == "scrollingSnip") {
    std::vector<CapturedMonitorFrame> mons;
    if (CaptureAllMonitorsFast(&mons)) {
      std::lock_guard<std::mutex> lock(g_precapture_mutex);
      g_precapture = PrecaptureSnapshot{};
      g_precapture.valid = true;
      g_precapture.captured_at = std::chrono::steady_clock::now();
      g_precapture.is_single_monitor = false;
      g_precapture.monitors = std::move(mons);
    }
  } else if (action == "fullScreenSnip") {
    POINT pt = {};
    if (!::GetCursorPos(&pt)) {
      pt.x = 0;
      pt.y = 0;
    }
    HMONITOR hmon = ::MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    if (hmon && ::GetMonitorInfoW(hmon, &mi)) {
      std::vector<uint8_t> bgra;
      if (CaptureSingleMonitorFast(hmon, mi.rcMonitor, &bgra)) {
        std::lock_guard<std::mutex> lock(g_precapture_mutex);
        g_precapture = PrecaptureSnapshot{};
        g_precapture.valid = true;
        g_precapture.captured_at = std::chrono::steady_clock::now();
        g_precapture.is_single_monitor = true;
        g_precapture.single_hmon = hmon;
        g_precapture.single_rect = mi.rcMonitor;
        g_precapture.single_bgra = std::move(bgra);
      }
    }
  }
}

bool ConsumePrecaptureMonitors(std::vector<CapturedMonitorFrame>* out_mons) {
  if (!out_mons) return false;
  std::lock_guard<std::mutex> lock(g_precapture_mutex);
  if (!g_precapture.valid || g_precapture.is_single_monitor) return false;
  auto age_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::steady_clock::now() - g_precapture.captured_at)
                    .count();
  if (age_ms > 1500 || g_precapture.monitors.empty()) {
    g_precapture = PrecaptureSnapshot{};
    return false;
  }
  *out_mons = std::move(g_precapture.monitors);
  g_precapture = PrecaptureSnapshot{};
  return true;
}

bool ConsumePrecaptureSingleMonitor(HMONITOR* out_hmon, RECT* out_rect,
                                    std::vector<uint8_t>* out_bgra) {
  if (!out_hmon || !out_rect || !out_bgra) return false;
  std::lock_guard<std::mutex> lock(g_precapture_mutex);
  if (!g_precapture.valid || !g_precapture.is_single_monitor) return false;
  auto age_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::steady_clock::now() - g_precapture.captured_at)
                    .count();
  if (age_ms > 1500 || g_precapture.single_bgra.empty()) {
    g_precapture = PrecaptureSnapshot{};
    return false;
  }
  *out_hmon = g_precapture.single_hmon;
  *out_rect = g_precapture.single_rect;
  *out_bgra = std::move(g_precapture.single_bgra);
  g_precapture = PrecaptureSnapshot{};
  return true;
}

// Gene - Nov, 24, 2026: Worker-thread WASAPI audio device enumerator that updates g_cached_audio_devices without blocking the Win32 UI thread.
EncodableList BuildAudioDeviceListFromCache() {
  std::lock_guard<std::mutex> lock(g_audio_cache_mutex);
  EncodableList list;
  for (const auto& kv : g_cached_audio_devices) {
    EncodableMap item;
    item[EncodableValue("id")] = EncodableValue(kv.first);
    item[EncodableValue("name")] = EncodableValue(kv.second);
    item[EncodableValue("isDefault")] = EncodableValue(
        !g_cached_default_audio_id.empty() &&
        kv.first == g_cached_default_audio_id);
    list.push_back(EncodableValue(item));
  }
  return list;
}

// Gene - Dec, 02, 2026: Use PlatformSafeResult so MethodResult is never destroyed off-platform-thread during shutdown.
void EnumerateWindowsAudioDevicesWorker(
    PlatformSafeResult opt_result, bool invalidate_overlay) {
  std::thread([opt_result, invalidate_overlay]() {
    HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    bool did_init = (com_hr == S_OK || com_hr == S_FALSE);

    std::vector<std::pair<std::string, std::string>> devices;
    std::string default_id_utf8;

    ComPtr<IMMDeviceEnumerator> enumerator;
    HRESULT hr = ::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                    CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
    if (SUCCEEDED(hr) && enumerator) {
      std::wstring default_id;
      ComPtr<IMMDevice> def_dev;
      if (SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eCapture, eConsole,
                                                        &def_dev)) &&
          def_dev) {
        LPWSTR raw_def_id = nullptr;
        if (SUCCEEDED(def_dev->GetId(&raw_def_id)) && raw_def_id) {
          default_id = raw_def_id;
          default_id_utf8 = WideToUtf8(default_id);
          ::CoTaskMemFree(raw_def_id);
        }
      }

      static const PROPERTYKEY kDevPKeyFriendlyName = {
          {0xa45c254e,
           0xdf1c,
           0x4efd,
           {0x80, 0x20, 0x67, 0xd1, 0x46, 0xa8, 0x50, 0xe0}},
          14};

      ComPtr<IMMDeviceCollection> collection;
      if (SUCCEEDED(enumerator->EnumAudioEndpoints(
              eCapture, DEVICE_STATE_ACTIVE, &collection)) &&
          collection) {
        UINT count = 0;
        collection->GetCount(&count);
        for (UINT i = 0; i < count; ++i) {
          ComPtr<IMMDevice> dev;
          if (FAILED(collection->Item(i, &dev)) || !dev) continue;

          LPWSTR raw_id = nullptr;
          std::wstring dev_id;
          if (SUCCEEDED(dev->GetId(&raw_id)) && raw_id) {
            dev_id = raw_id;
            ::CoTaskMemFree(raw_id);
          }
          if (dev_id.empty()) continue;

          std::wstring friendly_name = dev_id;
          ComPtr<IPropertyStore> props;
          if (SUCCEEDED(dev->OpenPropertyStore(STGM_READ, &props)) && props) {
            PROPVARIANT var_name;
            ::PropVariantInit(&var_name);
            if (SUCCEEDED(props->GetValue(kDevPKeyFriendlyName, &var_name))) {
              if (var_name.vt == VT_LPWSTR && var_name.pwszVal) {
                friendly_name = var_name.pwszVal;
              }
              ::PropVariantClear(&var_name);
            }
          }

          std::string id_u8 = WideToUtf8(dev_id);
          std::string name_u8 = WideToUtf8(friendly_name);
          devices.emplace_back(id_u8, name_u8.empty() ? id_u8 : name_u8);
        }
      }
    }

    // Gene - Dec, 2, 2026: release COM pointers before CoUninitialize
    enumerator.Reset();
    if (did_init) {
      ::CoUninitialize();
    }

    {
      std::lock_guard<std::mutex> lock(g_audio_cache_mutex);
      g_cached_audio_devices = std::move(devices);
      g_cached_default_audio_id = std::move(default_id_utf8);
    }
    g_audio_refresh_in_flight.store(false);

    if (opt_result || invalidate_overlay) {
      PostToPlatformThread([opt_result, invalidate_overlay]() {
        if (invalidate_overlay) {
          InvalidateActiveOverlayWindows();
        }
        if (opt_result) {
          opt_result->Success(EncodableValue(BuildAudioDeviceListFromCache()));
        }
      });
    }
  }).detach();
}

void InvokeDartMethod(const std::string& method, const EncodableValue& args) {
  PostToPlatformThread([method, args]() {
    auto gate = Gate();
    if (!gate || !gate->channel) return;
    gate->channel->InvokeMethod(method, std::make_unique<EncodableValue>(args));
  });
}

// ---------------------------------------------------------------------------
// WIC PNG Encoding & Decoding Helpers
// ---------------------------------------------------------------------------

bool EncodeBgraToPngBytes(const uint8_t* bgra_pixels, int width, int height,
                          int stride, std::vector<uint8_t>* out_png) {
  if (!bgra_pixels || width <= 0 || height <= 0 || !out_png) return false;

  ComPtr<IWICImagingFactory> factory;
  HRESULT hr = ::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&factory));
  if (FAILED(hr)) return false;

  ComPtr<IStream> stream;
  hr = ::CreateStreamOnHGlobal(nullptr, TRUE, &stream);
  if (FAILED(hr)) return false;

  ComPtr<IWICBitmapEncoder> encoder;
  hr = factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder);
  if (FAILED(hr)) return false;

  hr = encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache);
  if (FAILED(hr)) return false;

  ComPtr<IWICBitmapFrameEncode> frame;
  hr = encoder->CreateNewFrame(&frame, nullptr);
  if (FAILED(hr)) return false;

  hr = frame->Initialize(nullptr);
  if (FAILED(hr)) return false;

  hr = frame->SetSize(static_cast<UINT>(width), static_cast<UINT>(height));
  if (FAILED(hr)) return false;

  WICPixelFormatGUID format = GUID_WICPixelFormat32bppBGRA;
  hr = frame->SetPixelFormat(&format);
  if (FAILED(hr)) return false;

  if (stride <= 0) return false;
  const size_t total_bytes =
      static_cast<size_t>(stride) * static_cast<size_t>(height);
  if (total_bytes > UINT_MAX) return false;
  UINT buffer_size = static_cast<UINT>(total_bytes);
  hr = frame->WritePixels(
      static_cast<UINT>(height), static_cast<UINT>(stride), buffer_size,
      const_cast<BYTE*>(reinterpret_cast<const BYTE*>(bgra_pixels)));
  if (FAILED(hr)) return false;

  hr = frame->Commit();
  if (FAILED(hr)) return false;

  hr = encoder->Commit();
  if (FAILED(hr)) return false;

  HGLOBAL hglobal = nullptr;
  hr = ::GetHGlobalFromStream(stream.Get(), &hglobal);
  if (FAILED(hr) || !hglobal) return false;

  SIZE_T alloc_size = ::GlobalSize(hglobal);
  SIZE_T size = alloc_size;
  STATSTG stat = {};
  if (SUCCEEDED(stream->Stat(&stat, STATFLAG_NONAME)) &&
      stat.cbSize.QuadPart > 0) {
    size = static_cast<SIZE_T>(
        (std::min)(stat.cbSize.QuadPart, static_cast<ULONGLONG>(alloc_size)));
  }
  void* ptr = ::GlobalLock(hglobal);
  if (!ptr || size == 0) {
    if (ptr) ::GlobalUnlock(hglobal);
    return false;
  }

  out_png->assign(static_cast<const uint8_t*>(ptr),
                  static_cast<const uint8_t*>(ptr) + size);
  ::GlobalUnlock(hglobal);
  return true;
}

bool SaveBgraToPngFile(const uint8_t* bgra_pixels, int width, int height,
                       int stride, const std::wstring& path) {
  std::vector<uint8_t> png_bytes;
  if (!EncodeBgraToPngBytes(bgra_pixels, width, height, stride, &png_bytes)) {
    return false;
  }
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  BOOL ok = ::WriteFile(file, png_bytes.data(),
                        static_cast<DWORD>(png_bytes.size()), &written, nullptr);
  ::CloseHandle(file);
  return ok && static_cast<size_t>(written) == png_bytes.size();
}

bool DecodeImageBytesToBgra(const uint8_t* bytes, size_t size,
                            std::vector<uint8_t>* out_bgra, int* out_width,
                            int* out_height) {
  if (!bytes || size == 0 || !out_bgra || !out_width || !out_height) {
    return false;
  }
  ComPtr<IWICImagingFactory> factory;
  HRESULT hr = ::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&factory));
  if (FAILED(hr)) return false;

  ComPtr<IWICStream> stream;
  hr = factory->CreateStream(&stream);
  if (FAILED(hr)) return false;

  hr = stream->InitializeFromMemory(const_cast<BYTE*>(bytes),
                                    static_cast<DWORD>(size));
  if (FAILED(hr)) return false;

  ComPtr<IWICBitmapDecoder> decoder;
  hr = factory->CreateDecoderFromStream(
      stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder);
  if (FAILED(hr)) return false;

  ComPtr<IWICBitmapFrameDecode> frame;
  hr = decoder->GetFrame(0, &frame);
  if (FAILED(hr)) return false;

  UINT w = 0, h = 0;
  hr = frame->GetSize(&w, &h);
  if (FAILED(hr) || w == 0 || h == 0) return false;

  ComPtr<IWICFormatConverter> converter;
  hr = factory->CreateFormatConverter(&converter);
  if (FAILED(hr)) return false;

  hr = converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppBGRA,
                             WICBitmapDitherTypeNone, nullptr, 0.0,
                             WICBitmapPaletteTypeCustom);
  if (FAILED(hr)) return false;

  *out_width = static_cast<int>(w);
  *out_height = static_cast<int>(h);
  UINT stride = w * 4;
  out_bgra->resize(static_cast<size_t>(stride) * h);
  hr = converter->CopyPixels(nullptr, stride,
                             static_cast<UINT>(out_bgra->size()),
                             out_bgra->data());
  return SUCCEEDED(hr);
}

// ---------------------------------------------------------------------------
// Win32 Clipboard Image & File Helpers
// ---------------------------------------------------------------------------

bool CopyPngBytesToWin32Clipboard(const uint8_t* png_bytes, size_t png_size) {
  if (!png_bytes || png_size == 0) return false;
  std::vector<uint8_t> bgra;
  int width = 0, height = 0;
  if (!DecodeImageBytesToBgra(png_bytes, png_size, &bgra, &width, &height) ||
      width <= 0 || height <= 0) {
    return false;
  }

  ClipboardGuard clip(FindMainAppHwnd());
  if (!clip.opened) return false;
  if (!::EmptyClipboard()) return false;

  bool wrote_any = false;

  // 1. Register and set "PNG" clipboard format for modern apps
  UINT png_format = ::RegisterClipboardFormatW(L"PNG");
  if (png_format != 0) {
    HGLOBAL hpng = ::GlobalAlloc(GMEM_MOVEABLE, png_size);
    if (hpng) {
      void* ptr = ::GlobalLock(hpng);
      if (ptr) {
        std::memcpy(ptr, png_bytes, png_size);
        ::GlobalUnlock(hpng);
        if (::SetClipboardData(png_format, hpng) != nullptr) {
          wrote_any = true;
        } else {
          ::GlobalFree(hpng);
        }
      } else {
        ::GlobalFree(hpng);
      }
    }
  }

  // 2. Also set standard CF_DIB (bottom-up 32bpp BGRX) via Rust converter
  size_t pixel_bytes =
      static_cast<size_t>(width) * static_cast<size_t>(height) * 4;
  size_t dib_size = sizeof(BITMAPINFOHEADER) + pixel_bytes;
  HGLOBAL hdib = ::GlobalAlloc(GMEM_MOVEABLE, dib_size);
  if (hdib) {
    uint8_t* ptr = static_cast<uint8_t*>(::GlobalLock(hdib));
    if (ptr) {
      BITMAPINFOHEADER bih = {};
      bih.biSize = sizeof(BITMAPINFOHEADER);
      bih.biWidth = width;
      bih.biHeight = height;  // Bottom-up for CF_DIB compatibility
      bih.biPlanes = 1;
      bih.biBitCount = 32;
      bih.biCompression = BI_RGB;
      bih.biSizeImage = static_cast<DWORD>(pixel_bytes);
      std::memcpy(ptr, &bih, sizeof(BITMAPINFOHEADER));

      uint8_t* dst_pixels = ptr + sizeof(BITMAPINFOHEADER);
      int stride = width * 4;
      bool conv_ok = snipsnap_bgra_to_bottom_up_bgrx(
          bgra.data(), width, height, stride, dst_pixels, stride);
      ::GlobalUnlock(hdib);
      if (conv_ok && ::SetClipboardData(CF_DIB, hdib) != nullptr) {
        wrote_any = true;
      } else {
        ::GlobalFree(hdib);
      }
    } else {
      ::GlobalFree(hdib);
    }
  }

  return wrote_any;
}

bool PasteWin32ClipboardToPngFile(const std::wstring& target_path) {
  std::vector<uint8_t> bgra;
  int w = 0;
  int h = 0;
  bool decoded = false;

  {
    ClipboardGuard clip(FindMainAppHwnd());
    if (!clip.opened) return false;

    UINT png_format = ::RegisterClipboardFormatW(L"PNG");
    if (png_format != 0 && ::IsClipboardFormatAvailable(png_format)) {
      HANDLE hdata = ::GetClipboardData(png_format);
      if (hdata) {
        SIZE_T size = ::GlobalSize(hdata);
        const uint8_t* ptr = static_cast<const uint8_t*>(::GlobalLock(hdata));
        if (ptr && size > 0) {
          decoded = DecodeImageBytesToBgra(ptr, size, &bgra, &w, &h);
        }
        if (ptr) ::GlobalUnlock(hdata);
      }
    }

    if (!decoded) {
      UINT dib_formats[] = {CF_DIBV5, CF_DIB};
      for (UINT fmt : dib_formats) {
        if (!::IsClipboardFormatAvailable(fmt)) continue;
        HANDLE hdib = ::GetClipboardData(fmt);
        if (!hdib) continue;
        SIZE_T dib_size = ::GlobalSize(hdib);
        const uint8_t* ptr = static_cast<const uint8_t*>(::GlobalLock(hdib));
        if (ptr && dib_size >= 40) {
          SnipSnapImageBuffer rust_buf = {};
          if (snipsnap_decode_dib_to_bgra(ptr, static_cast<size_t>(dib_size),
                                          &rust_buf) &&
              rust_buf.data && rust_buf.width > 0 && rust_buf.height > 0) {
            w = rust_buf.width;
            h = rust_buf.height;
            bgra.assign(rust_buf.data, rust_buf.data + rust_buf.len);
            decoded = true;
          }
          snipsnap_buffer_free(&rust_buf);
        }
        if (ptr) ::GlobalUnlock(hdib);
        if (decoded) break;
      }
    }
  }

  if (!decoded || bgra.empty() || w <= 0 || h <= 0) {
    return false;
  }
  return SaveBgraToPngFile(bgra.data(), w, h, w * 4, target_path);
}

bool CopyFileToWin32Clipboard(const std::wstring& file_path) {
  if (file_path.empty()) return false;
  ClipboardGuard clip(FindMainAppHwnd());
  if (!clip.opened) return false;
  if (!::EmptyClipboard()) return false;

  size_t path_bytes = (file_path.size() + 2) * sizeof(wchar_t);
  size_t total_bytes = sizeof(DROPFILES) + path_bytes;
  HGLOBAL hdrop = ::GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT, total_bytes);
  if (!hdrop) return false;

  uint8_t* ptr = static_cast<uint8_t*>(::GlobalLock(hdrop));
  if (!ptr) {
    ::GlobalFree(hdrop);
    return false;
  }

  DROPFILES* df = reinterpret_cast<DROPFILES*>(ptr);
  df->pFiles = sizeof(DROPFILES);
  df->fWide = TRUE;
  wchar_t* dst = reinterpret_cast<wchar_t*>(ptr + sizeof(DROPFILES));
  std::memcpy(dst, file_path.c_str(), file_path.size() * sizeof(wchar_t));
  dst[file_path.size()] = L'\0';
  dst[file_path.size() + 1] = L'\0';

  ::GlobalUnlock(hdrop);
  bool ok = ::SetClipboardData(CF_HDROP, hdrop) != nullptr;
  if (!ok) ::GlobalFree(hdrop);
  return ok;
}

}  // namespace snipsnap_win

// Gene - Dec, 2, 2026: dispatch platform tasks via HWND_MESSAGE instead of Flutter 3.47.1's broken PostPlatformThreadTask
bool PostToPlatformThread(std::function<void()> fn) {
  if (!fn) return false;
  HWND target = nullptr;
  bool should_post = false;
  {
    auto& q = snipsnap_win::TaskQueue();
    std::lock_guard<std::mutex> lock(q.mutex);
    if (!q.active || !q.hwnd) {
      return false;
    }
    q.tasks.push_back(std::move(fn));
    if (!q.wakeup_posted) {
      q.wakeup_posted = true;
      target = q.hwnd;
      should_post = true;
    }
  }
  if (should_post) {
    if (!::PostMessageW(target, snipsnap_win::kMsgRunPlatformTasks, 0, 0)) {
      auto& q = snipsnap_win::TaskQueue();
      std::lock_guard<std::mutex> lock(q.mutex);
      q.wakeup_posted = false;
    }
  }
  return true;
}
