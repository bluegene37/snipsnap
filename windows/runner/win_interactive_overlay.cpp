// Gene - Dec, 26, 2026: extracted Win32 interactive capture and recording overlay from capture_handler.cpp
#include "win_interactive_overlay.h"

#include <windows.h>
#include <windowsx.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "crash_reporter.h"
#include "dxgi_capture.h"
#include "snipsnap_core.h"

namespace snipsnap_win {

int OverlayScalePx(int px, double scale) {
  return static_cast<int>(std::lround(static_cast<double>(px) * scale));
}

RECT GetMonitorRectForScreenPoint(POINT screen_pt) {
  HMONITOR hmon = ::MonitorFromPoint(screen_pt, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {};
  mi.cbSize = sizeof(mi);
  if (hmon && ::GetMonitorInfoW(hmon, &mi)) {
    return mi.rcMonitor;
  }
  int vx = ::GetSystemMetrics(SM_XVIRTUALSCREEN);
  int vy = ::GetSystemMetrics(SM_YVIRTUALSCREEN);
  int vw = ::GetSystemMetrics(SM_CXVIRTUALSCREEN);
  int vh = ::GetSystemMetrics(SM_CYVIRTUALSCREEN);
  return RECT{vx, vy, vx + vw, vy + vh};
}

RECT GetCursorMonitorScreenRect() {
  POINT pt = {};
  if (!::GetCursorPos(&pt)) {
    pt.x = 0;
    pt.y = 0;
  }
  return GetMonitorRectForScreenPoint(pt);
}

void DrawRoundedPill(HDC hdc, const RECT& r, COLORREF fill, COLORREF border,
                     const std::wstring& label, COLORREF text_color,
                     int corner) {
  HBRUSH br = ::CreateSolidBrush(fill);
  HPEN pen = ::CreatePen(PS_SOLID, 1, border);
  HGDIOBJ old_br = ::SelectObject(hdc, br);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  ::RoundRect(hdc, r.left, r.top, r.right, r.bottom, corner, corner);
  ::SelectObject(hdc, old_br);
  ::SelectObject(hdc, old_pen);
  ::DeleteObject(br);
  ::DeleteObject(pen);
  ::SetBkMode(hdc, TRANSPARENT);
  ::SetTextColor(hdc, text_color);
  RECT txt = r;
  ::DrawTextW(hdc, label.c_str(), -1, &txt,
              DT_CENTER | DT_VCENTER | DT_SINGLELINE);
}

namespace {

constexpr UINT kMsgOverlayCancel = WM_APP + 210;
constexpr UINT kMsgOverlayConfirm = WM_APP + 211;

std::atomic<bool> g_overlay_hook_active{false};
std::atomic<HWND> g_overlay_primary_hwnd{nullptr};

struct OverlayMonitorPane {
  HWND hwnd = nullptr;
  HMONITOR hmon = nullptr;
  RECT screen_rect = {0, 0, 0, 0};
  int width = 0;
  int height = 0;
  double dpi_scale = 1.0;

  HBITMAP screen_bitmap = nullptr;
  uint8_t* screen_bits = nullptr;
  HBITMAP dim_bitmap = nullptr;

  HDC scr_dc = nullptr;
  HGDIOBJ scr_old_bmp = nullptr;
  HDC dim_dc = nullptr;
  HGDIOBJ dim_old_bmp = nullptr;
  HDC backbuf_dc = nullptr;
  HBITMAP backbuf_bitmap = nullptr;
  HGDIOBJ backbuf_old_bmp = nullptr;

  HFONT font_ui = nullptr;
  HFONT font_bold = nullptr;
  bool has_last_chrome = false;
  RECT last_chrome_bounds = {0, 0, 0, 0};

  void CleanupResources() {
    if (hwnd) {
      ::DestroyWindow(hwnd);
      hwnd = nullptr;
    }
    if (scr_dc) {
      if (scr_old_bmp) {
        ::SelectObject(scr_dc, scr_old_bmp);
        scr_old_bmp = nullptr;
      }
      ::DeleteDC(scr_dc);
      scr_dc = nullptr;
    }
    if (dim_dc) {
      if (dim_old_bmp) {
        ::SelectObject(dim_dc, dim_old_bmp);
        dim_old_bmp = nullptr;
      }
      ::DeleteDC(dim_dc);
      dim_dc = nullptr;
    }
    if (backbuf_dc) {
      if (backbuf_old_bmp) {
        ::SelectObject(backbuf_dc, backbuf_old_bmp);
        backbuf_old_bmp = nullptr;
      }
      ::DeleteDC(backbuf_dc);
      backbuf_dc = nullptr;
    }
    if (backbuf_bitmap) {
      ::DeleteObject(backbuf_bitmap);
      backbuf_bitmap = nullptr;
    }
    if (dim_bitmap) {
      ::DeleteObject(dim_bitmap);
      dim_bitmap = nullptr;
    }
    if (screen_bitmap) {
      ::DeleteObject(screen_bitmap);
      screen_bitmap = nullptr;
    }
    if (font_ui) {
      ::DeleteObject(font_ui);
      font_ui = nullptr;
    }
    if (font_bold) {
      ::DeleteObject(font_bold);
      font_bold = nullptr;
    }
    screen_bits = nullptr;
  }
};

struct InteractiveOverlayState {
  std::vector<OverlayMonitorPane> panes;
  int active_pane = 0;

  std::wstring target_path;
  std::string initial_mode = "capture";
  std::unique_ptr<CaptureMethodResult> pending_result;

  int selected_fps = 60;
  bool record_mic = false;
  std::string mic_device_id;
  std::vector<std::pair<std::string, std::string>> mic_devices;
  bool record_sys_audio = true;
  bool record_cursor = true;
  bool highlight_clicks = true;
  bool is_full_screen_preset = false;

  enum class Mode { kIdle, kDrawing, kAdjusting, kMoving, kResizing };
  Mode mode = Mode::kIdle;
  bool has_selection = false;
  RECT sel = {0, 0, 0, 0};  // Local pixels in panes[active_pane]
  POINT drag_start = {0, 0};
  RECT sel_at_start = {0, 0, 0, 0};
  int active_grip = -1;  // 0..7 corners/edges

  RECT capture_btn = {0, 0, 0, 0};
  RECT record_btn = {0, 0, 0, 0};
  RECT scroll_btn = {0, 0, 0, 0};
  RECT cancel_btn = {0, 0, 0, 0};
  RECT preset_full_btn = {0, 0, 0, 0};
  RECT preset_1080_btn = {0, 0, 0, 0};
  RECT preset_720_btn = {0, 0, 0, 0};
  RECT tb_full_btn = {0, 0, 0, 0};
  RECT tb_1080_btn = {0, 0, 0, 0};
  RECT tb_720_btn = {0, 0, 0, 0};
  RECT fps_btn = {0, 0, 0, 0};
  RECT mic_btn = {0, 0, 0, 0};
  RECT mic_cycle_btn = {0, 0, 0, 0};
  RECT sys_audio_btn = {0, 0, 0, 0};
  RECT cursor_btn = {0, 0, 0, 0};
  RECT mode_snip_btn = {0, 0, 0, 0};
  HHOOK key_hook = nullptr;
  bool keep_main_window_hidden = false;
  bool settled = false;
};

InteractiveOverlayState g_overlay;

OverlayMonitorPane* ActiveOverlayPane() {
  if (g_overlay.active_pane < 0 ||
      g_overlay.active_pane >= static_cast<int>(g_overlay.panes.size())) {
    return nullptr;
  }
  return &g_overlay.panes[static_cast<size_t>(g_overlay.active_pane)];
}

void ComputeOverlayGripPoints(const RECT& s, POINT out_pts[8]) {
  LONG cx = (s.left + s.right) / 2;
  LONG cy = (s.top + s.bottom) / 2;
  out_pts[0] = {s.left, s.top};      // NW
  out_pts[1] = {cx, s.top};          // N
  out_pts[2] = {s.right, s.top};     // NE
  out_pts[3] = {s.right, cy};        // E
  out_pts[4] = {s.right, s.bottom};  // SE
  out_pts[5] = {cx, s.bottom};       // S
  out_pts[6] = {s.left, s.bottom};   // SW
  out_pts[7] = {s.left, cy};         // W
}

int HitTestOverlayGrip(const RECT& s, POINT pt, double dpi_scale) {
  if ((s.right - s.left) < 12 || (s.bottom - s.top) < 12) return -1;
  POINT pts[8];
  ComputeOverlayGripPoints(s, pts);
  LONG hit_half = static_cast<LONG>(OverlayScalePx(7, dpi_scale));
  for (int i = 0; i < 8; ++i) {
    RECT r = {pts[i].x - hit_half, pts[i].y - hit_half,
              pts[i].x + hit_half, pts[i].y + hit_half};
    if (::PtInRect(&r, pt)) return i;
  }
  return -1;
}

void ClearOverlayButtonRects() {
  g_overlay.capture_btn = {0, 0, 0, 0};
  g_overlay.record_btn = {0, 0, 0, 0};
  g_overlay.scroll_btn = {0, 0, 0, 0};
  g_overlay.cancel_btn = {0, 0, 0, 0};
  g_overlay.preset_full_btn = {0, 0, 0, 0};
  g_overlay.preset_1080_btn = {0, 0, 0, 0};
  g_overlay.preset_720_btn = {0, 0, 0, 0};
  g_overlay.tb_full_btn = {0, 0, 0, 0};
  g_overlay.tb_1080_btn = {0, 0, 0, 0};
  g_overlay.tb_720_btn = {0, 0, 0, 0};
  g_overlay.fps_btn = {0, 0, 0, 0};
  g_overlay.mic_btn = {0, 0, 0, 0};
  g_overlay.mic_cycle_btn = {0, 0, 0, 0};
  g_overlay.sys_audio_btn = {0, 0, 0, 0};
  g_overlay.cursor_btn = {0, 0, 0, 0};
  g_overlay.mode_snip_btn = {0, 0, 0, 0};
}

void InvalidateOverlayPaneDirty(int pane_idx, bool force_full = false) {
  if (pane_idx < 0 ||
      pane_idx >= static_cast<int>(g_overlay.panes.size())) {
    return;
  }
  OverlayMonitorPane& pane = g_overlay.panes[static_cast<size_t>(pane_idx)];
  if (!pane.hwnd || !::IsWindow(pane.hwnd)) return;

  if (force_full || !pane.has_last_chrome) {
    ::InvalidateRect(pane.hwnd, nullptr, FALSE);
    return;
  }

  RECT next_est = {0, 0, 0, 0};
  if (pane_idx == g_overlay.active_pane) {
    if (g_overlay.has_selection) {
      int pad_x = OverlayScalePx(24, pane.dpi_scale);
      int pad_top = OverlayScalePx(44, pane.dpi_scale);
      int pad_bot = OverlayScalePx(84, pane.dpi_scale);
      int sl = static_cast<int>(g_overlay.sel.left);
      int st = static_cast<int>(g_overlay.sel.top);
      int sr = static_cast<int>(g_overlay.sel.right);
      int sb = static_cast<int>(g_overlay.sel.bottom);
      RECT sel_band = {
          (std::max)(0, sl - pad_x),
          (std::max)(0, st - pad_top),
          (std::min)(pane.width, sr + pad_x),
          (std::min)(pane.height, sb + pad_bot),
      };
      // Include horizontal span for wide centered/clamped toolbars near selection edge
      RECT tb_band = {
          0,
          (std::max)(0, (std::min)(st - pad_top,
                                   sb - OverlayScalePx(90, pane.dpi_scale))),
          pane.width,
          (std::min)(pane.height, sb + pad_bot),
      };
      ::UnionRect(&next_est, &sel_band, &tb_band);
    } else if (g_overlay.initial_mode == "record") {
      next_est = {
          0,
          (std::max)(0, pane.height - OverlayScalePx(120, pane.dpi_scale)),
          pane.width,
          pane.height,
      };
    }
  }

  RECT dirty = {};
  if (::IsRectEmpty(&next_est)) {
    dirty = pane.last_chrome_bounds;
  } else {
    ::UnionRect(&dirty, &pane.last_chrome_bounds, &next_est);
  }
  if (::IsRectEmpty(&dirty)) {
    ::InvalidateRect(pane.hwnd, nullptr, FALSE);
    return;
  }
  dirty.left = std::clamp(dirty.left, LONG{0}, static_cast<LONG>(pane.width));
  dirty.top = std::clamp(dirty.top, LONG{0}, static_cast<LONG>(pane.height));
  dirty.right = std::clamp(dirty.right, LONG{0}, static_cast<LONG>(pane.width));
  dirty.bottom =
      std::clamp(dirty.bottom, LONG{0}, static_cast<LONG>(pane.height));
  if (dirty.right > dirty.left && dirty.bottom > dirty.top) {
    ::InvalidateRect(pane.hwnd, &dirty, FALSE);
  }
}

LRESULT CALLBACK OverlayLowLevelKeyboardProc(int ncode, WPARAM wparam,
                                             LPARAM lparam) {
  if (ncode == HC_ACTION &&
      (wparam == WM_KEYDOWN || wparam == WM_SYSKEYDOWN) &&
      g_overlay_hook_active.load(std::memory_order_relaxed)) {
    const auto* kb = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lparam);
    HWND target = g_overlay_primary_hwnd.load(std::memory_order_relaxed);
    if (kb && target) {
      if (kb->vkCode == VK_ESCAPE) {
        ::PostMessageW(target, kMsgOverlayCancel, 0, 0);
        return 1;
      }
      if (kb->vkCode == VK_RETURN || kb->vkCode == VK_SPACE) {
        bool mod_down = (::GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0 ||
                        (::GetAsyncKeyState(VK_MENU) & 0x8000) != 0 ||
                        (::GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0;
        if (!mod_down) {
          ::PostMessageW(target, kMsgOverlayConfirm, 0, 0);
          return 1;
        }
      }
    }
  }
  return ::CallNextHookEx(nullptr, ncode, wparam, lparam);
}

void UninstallOverlayKeyboardHook() {
  g_overlay_hook_active.store(false);
  g_overlay_primary_hwnd.store(nullptr);
  if (g_overlay.key_hook) {
    ::UnhookWindowsHookEx(g_overlay.key_hook);
    g_overlay.key_hook = nullptr;
  }
}

void FinishOverlayWithString(const std::string& val) {
  if (g_overlay.settled) return;
  g_overlay.settled = true;
  auto res = std::move(g_overlay.pending_result);
  CloseInteractiveOverlay();
  if (res) res->Success(EncodableValue(val));
}

void FinishOverlayCancelled() {
  if (g_overlay.settled) return;
  g_overlay.settled = true;
  auto res = std::move(g_overlay.pending_result);
  CloseInteractiveOverlay();
  if (res) res->Success(EncodableValue());
}

void SettleOverlayCapture(OverlayMonitorPane* pane, RECT r) {
  RecordCrashBreadcrumb("SettleOverlayCapture:enter");
  if (!pane || !pane->screen_bits) {
    FinishOverlayCancelled();
    return;
  }
  int rx = std::clamp(static_cast<int>(r.left), 0, pane->width);
  int ry = std::clamp(static_cast<int>(r.top), 0, pane->height);
  int rw = std::clamp(static_cast<int>(r.right - r.left), 0, pane->width - rx);
  int rh = std::clamp(static_cast<int>(r.bottom - r.top), 0, pane->height - ry);
  if (rw <= 0 || rh <= 0) {
    FinishOverlayCancelled();
    return;
  }

  const int virt_x = static_cast<int>(pane->screen_rect.left) + rx;
  const int virt_y = static_cast<int>(pane->screen_rect.top) + ry;

  std::vector<uint8_t> cropped(static_cast<size_t>(rw) *
                               static_cast<size_t>(rh) * 4);
  size_t src_stride = static_cast<size_t>(pane->width) * 4;
  size_t dst_stride = static_cast<size_t>(rw) * 4;
  for (int row = 0; row < rh; ++row) {
    const uint8_t* s = pane->screen_bits +
                       static_cast<size_t>(ry + row) * src_stride +
                       static_cast<size_t>(rx) * 4;
    uint8_t* d = cropped.data() + static_cast<size_t>(row) * dst_stride;
    std::memcpy(d, s, dst_stride);
  }
  for (size_t i = 3; i < cropped.size(); i += 4) {
    cropped[i] = 0xFF;
  }

  if (g_overlay.settled) return;
  g_overlay.settled = true;
  const bool keep_hidden = g_overlay.keep_main_window_hidden;
  auto res = std::move(g_overlay.pending_result);
  std::wstring target_w = g_overlay.target_path;
  CloseInteractiveOverlay();
  RecordCrashBreadcrumb("SettleOverlayCapture:closed_overlay");

  EncodableMap region_payload;
  region_payload[EncodableValue("x")] =
      EncodableValue(static_cast<double>(virt_x));
  region_payload[EncodableValue("y")] =
      EncodableValue(static_cast<double>(virt_y));
  region_payload[EncodableValue("width")] =
      EncodableValue(static_cast<double>(rw));
  region_payload[EncodableValue("height")] =
      EncodableValue(static_cast<double>(rh));
  region_payload[EncodableValue("coordinateSpace")] =
      EncodableValue(std::string("virtualPixels"));
  InvokeDartMethod("onLastCaptureRegion", EncodableValue(region_payload));
  (void)keep_hidden;

  PlatformSafeResult shared_res(std::move(res));
  std::thread([pixels = std::move(cropped), rw, rh, dst_stride, target_w,
               shared_res]() mutable {
    RecordCrashBreadcrumb("SettleOverlayCapture:save_start");
    HRESULT co_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    bool did_init = (co_hr == S_OK || co_hr == S_FALSE);
    bool ok = SaveBgraToPngFile(pixels.data(), rw, rh,
                                static_cast<int>(dst_stride), target_w);
    if (did_init) {
      ::CoUninitialize();
    }
    RecordCrashBreadcrumb(ok ? "SettleOverlayCapture:save_ok"
                             : "SettleOverlayCapture:save_fail");
    std::string utf8_path = ok ? WideToUtf8(target_w) : std::string();
    PostToPlatformThread([shared_res, ok, utf8_path]() {
      RecordCrashBreadcrumb("SettleOverlayCapture:reply");
      if (!shared_res) return;
      if (ok) {
        shared_res->Success(EncodableValue(utf8_path));
      } else {
        shared_res->Success(EncodableValue());
      }
    });
  }).detach();
}

void SettleOverlayRecord(OverlayMonitorPane* pane, RECT r,
                         bool full_screen_flag) {
  if (!pane) {
    FinishOverlayCancelled();
    return;
  }
  int rx = static_cast<int>(pane->screen_rect.left) +
           std::clamp(static_cast<int>(r.left), 0, pane->width);
  int ry = static_cast<int>(pane->screen_rect.top) +
           std::clamp(static_cast<int>(r.top), 0, pane->height);
  int rw = std::clamp(static_cast<int>(r.right - r.left), 16, pane->width);
  int rh = std::clamp(static_cast<int>(r.bottom - r.top), 16, pane->height);
  std::ostringstream oss;
  oss << "record:" << rx << ":" << ry << ":" << rw << ":" << rh << ":"
      << g_overlay.selected_fps << ":" << (g_overlay.record_mic ? 1 : 0) << ":"
      << (g_overlay.record_sys_audio ? 1 : 0) << ":"
      << (g_overlay.record_cursor ? 1 : 0) << ":"
      << (g_overlay.highlight_clicks ? 1 : 0) << ":"
      << (full_screen_flag ? 1 : 0) << ":"
      << UriEncodeUtf8(g_overlay.mic_device_id);
  FinishOverlayWithString(oss.str());
}

void SettleOverlayScroll(OverlayMonitorPane* pane, RECT r) {
  if (!pane) {
    FinishOverlayCancelled();
    return;
  }
  int rx = static_cast<int>(pane->screen_rect.left) +
           std::clamp(static_cast<int>(r.left), 0, pane->width);
  int ry = static_cast<int>(pane->screen_rect.top) +
           std::clamp(static_cast<int>(r.top), 0, pane->height);
  int rw = std::clamp(static_cast<int>(r.right - r.left), 24, pane->width);
  int rh = std::clamp(static_cast<int>(r.bottom - r.top), 24, pane->height);
  std::ostringstream oss;
  oss << "scrolling:" << rx << ":" << ry << ":" << rw << ":" << rh;
  FinishOverlayWithString(oss.str());
  SetMainWindowVisible(false);
}

void ConfirmOverlaySelection() {
  OverlayMonitorPane* pane = ActiveOverlayPane();
  if (!pane) {
    FinishOverlayCancelled();
    return;
  }
  bool full = !g_overlay.has_selection || g_overlay.is_full_screen_preset;
  RECT target = g_overlay.has_selection
                    ? g_overlay.sel
                    : RECT{0, 0, pane->width, pane->height};
  if (g_overlay.initial_mode == "record") {
    SettleOverlayRecord(pane, target, full);
  } else if (g_overlay.initial_mode == "scrolling") {
    SettleOverlayScroll(pane, target);
  } else {
    SettleOverlayCapture(pane, target);
  }
}

void ApplyOverlayPresetSize(int target_w, int target_h, bool full_screen) {
  OverlayMonitorPane* pane = ActiveOverlayPane();
  if (!pane) return;
  int mon_w = (std::max)(16, pane->width);
  int mon_h = (std::max)(16, pane->height);
  if (full_screen || target_w <= 0 || target_h <= 0) {
    g_overlay.sel = {0, 0, mon_w, mon_h};
    g_overlay.is_full_screen_preset = true;
  } else {
    int rw = (std::min)(target_w, mon_w);
    int rh = (std::min)(target_h, mon_h);
    int left = (std::max)(0, (mon_w - rw) / 2);
    int top = (std::max)(0, (mon_h - rh) / 2);
    g_overlay.sel = {left, top, left + rw, top + rh};
    g_overlay.is_full_screen_preset = (rw == mon_w && rh == mon_h);
  }
  g_overlay.has_selection = true;
  g_overlay.mode = InteractiveOverlayState::Mode::kAdjusting;
  g_overlay.active_grip = -1;
  InvalidateOverlayPaneDirty(g_overlay.active_pane, true);
}

void CycleOverlayMicDevice() {
  if (g_overlay.mic_devices.empty()) return;
  size_t cur_idx = 0;
  bool found = false;
  for (size_t i = 0; i < g_overlay.mic_devices.size(); ++i) {
    if (g_overlay.mic_devices[i].first == g_overlay.mic_device_id) {
      cur_idx = i;
      found = true;
      break;
    }
  }
  size_t next_idx = found ? ((cur_idx + 1) % g_overlay.mic_devices.size()) : 0;
  g_overlay.mic_device_id = g_overlay.mic_devices[next_idx].first;
  g_overlay.record_mic = true;
}

std::wstring GetOverlaySelectedMicLabel() {
  for (const auto& kv : g_overlay.mic_devices) {
    if (kv.first == g_overlay.mic_device_id && !kv.second.empty()) {
      std::wstring w = Utf8ToWide(kv.second);
      if (w.size() > 24) w = w.substr(0, 21) + L"...";
      return w;
    }
  }
  if (!g_overlay.mic_devices.empty()) {
    std::wstring w = Utf8ToWide(g_overlay.mic_devices.front().second);
    if (w.size() > 24) w = w.substr(0, 21) + L"...";
    return w;
  }
  return L"Default Mic";
}

void PopulateOverlayMicDevices() {
  {
    std::lock_guard<std::mutex> lock(g_audio_cache_mutex);
    g_overlay.mic_devices = g_cached_audio_devices;
  }
  if (g_overlay.mic_devices.empty() &&
      !g_audio_refresh_in_flight.exchange(true)) {
    EnumerateWindowsAudioDevicesWorker(nullptr, true);
  }
}

void UpdateChromeUnion(RECT* acc, bool* has_acc, const RECT& r) {
  if (r.right <= r.left || r.bottom <= r.top) return;
  if (!*has_acc) {
    *acc = r;
    *has_acc = true;
  } else {
    ::UnionRect(acc, acc, &r);
  }
}

LRESULT CALLBACK OverlayWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                LPARAM lparam) {
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return ::DefWindowProcW(hwnd, msg, wparam, lparam);
  }

  int pane_idx = static_cast<int>(
      reinterpret_cast<intptr_t>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA)));
  OverlayMonitorPane* pane =
      (pane_idx >= 0 && pane_idx < static_cast<int>(g_overlay.panes.size()))
          ? &g_overlay.panes[static_cast<size_t>(pane_idx)]
          : nullptr;

  switch (msg) {
    case WM_ERASEBKGND:
      return 1;

    case kMsgOverlayCancel:
      FinishOverlayCancelled();
      return 0;

    case kMsgOverlayConfirm:
      ConfirmOverlaySelection();
      return 0;

    case WM_SETCURSOR: {
      if (LOWORD(lparam) == HTCLIENT && pane) {
        POINT pt = {};
        ::GetCursorPos(&pt);
        ::ScreenToClient(hwnd, &pt);
        LPCWSTR cur = IDC_CROSS;
        auto in_btn = [&](const RECT& r) {
          return (r.right > r.left && r.bottom > r.top) && ::PtInRect(&r, pt);
        };
        if (pane_idx == g_overlay.active_pane) {
          if (in_btn(g_overlay.cancel_btn) || in_btn(g_overlay.capture_btn) ||
              in_btn(g_overlay.record_btn) || in_btn(g_overlay.scroll_btn) ||
              in_btn(g_overlay.preset_full_btn) ||
              in_btn(g_overlay.preset_1080_btn) ||
              in_btn(g_overlay.preset_720_btn) ||
              in_btn(g_overlay.tb_full_btn) ||
              in_btn(g_overlay.tb_1080_btn) ||
              in_btn(g_overlay.tb_720_btn) || in_btn(g_overlay.fps_btn) ||
              in_btn(g_overlay.mic_btn) || in_btn(g_overlay.mic_cycle_btn) ||
              in_btn(g_overlay.sys_audio_btn) ||
              in_btn(g_overlay.cursor_btn) ||
              in_btn(g_overlay.mode_snip_btn)) {
            cur = IDC_HAND;
          } else if (g_overlay.has_selection &&
                     (g_overlay.mode == InteractiveOverlayState::Mode::kAdjusting ||
                      g_overlay.mode == InteractiveOverlayState::Mode::kResizing)) {
            int grip =
                (g_overlay.mode == InteractiveOverlayState::Mode::kResizing)
                    ? g_overlay.active_grip
                    : HitTestOverlayGrip(g_overlay.sel, pt, pane->dpi_scale);
            if (grip == 0 || grip == 4) {
              cur = IDC_SIZENWSE;
            } else if (grip == 1 || grip == 5) {
              cur = IDC_SIZENS;
            } else if (grip == 2 || grip == 6) {
              cur = IDC_SIZENESW;
            } else if (grip == 3 || grip == 7) {
              cur = IDC_SIZEWE;
            } else if (::PtInRect(&g_overlay.sel, pt)) {
              cur = IDC_SIZEALL;
            }
          } else if (g_overlay.mode == InteractiveOverlayState::Mode::kMoving) {
            cur = IDC_SIZEALL;
          }
        }
        ::SetCursor(::LoadCursorW(nullptr, cur));
        return TRUE;
      }
      break;
    }

    case WM_KEYDOWN: {
      if (wparam == VK_ESCAPE) {
        FinishOverlayCancelled();
        return 0;
      }
      if (wparam == VK_RETURN || wparam == VK_SPACE) {
        ConfirmOverlaySelection();
        return 0;
      }
      break;
    }

    case WM_RBUTTONDOWN:
      FinishOverlayCancelled();
      return 0;

    case WM_LBUTTONDOWN: {
      if (!pane) return 0;
      POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      int prev_active = g_overlay.active_pane;
      if (prev_active != pane_idx) {
        g_overlay.active_pane = pane_idx;
        g_overlay.has_selection = false;
        g_overlay.mode = InteractiveOverlayState::Mode::kIdle;
        g_overlay.active_grip = -1;
        g_overlay.is_full_screen_preset = false;
        ClearOverlayButtonRects();
        InvalidateOverlayPaneDirty(prev_active, true);
      }

      g_overlay.drag_start = pt;
      if (!g_overlay.has_selection && g_overlay.initial_mode == "record") {
        if (::PtInRect(&g_overlay.cancel_btn, pt)) {
          FinishOverlayCancelled();
          return 0;
        }
        if (::PtInRect(&g_overlay.preset_full_btn, pt)) {
          ApplyOverlayPresetSize(0, 0, true);
          return 0;
        }
        if (::PtInRect(&g_overlay.preset_1080_btn, pt)) {
          ApplyOverlayPresetSize(1920, 1080, false);
          return 0;
        }
        if (::PtInRect(&g_overlay.preset_720_btn, pt)) {
          ApplyOverlayPresetSize(1280, 720, false);
          return 0;
        }
      }
      if (g_overlay.mode == InteractiveOverlayState::Mode::kAdjusting &&
          g_overlay.has_selection) {
        if (::PtInRect(&g_overlay.cancel_btn, pt)) {
          FinishOverlayCancelled();
          return 0;
        }
        if (g_overlay.initial_mode == "record") {
          if (::PtInRect(&g_overlay.tb_full_btn, pt)) {
            ApplyOverlayPresetSize(0, 0, true);
            return 0;
          }
          if (::PtInRect(&g_overlay.tb_1080_btn, pt)) {
            ApplyOverlayPresetSize(1920, 1080, false);
            return 0;
          }
          if (::PtInRect(&g_overlay.tb_720_btn, pt)) {
            ApplyOverlayPresetSize(1280, 720, false);
            return 0;
          }
          if (::PtInRect(&g_overlay.fps_btn, pt)) {
            g_overlay.selected_fps = (g_overlay.selected_fps == 60) ? 30 : 60;
            InvalidateOverlayPaneDirty(pane_idx);
            return 0;
          }
          if (::PtInRect(&g_overlay.mic_btn, pt)) {
            g_overlay.record_mic = !g_overlay.record_mic;
            InvalidateOverlayPaneDirty(pane_idx);
            return 0;
          }
          if (::PtInRect(&g_overlay.mic_cycle_btn, pt)) {
            CycleOverlayMicDevice();
            InvalidateOverlayPaneDirty(pane_idx);
            return 0;
          }
          if (::PtInRect(&g_overlay.sys_audio_btn, pt)) {
            g_overlay.record_sys_audio = !g_overlay.record_sys_audio;
            InvalidateOverlayPaneDirty(pane_idx);
            return 0;
          }
          if (::PtInRect(&g_overlay.cursor_btn, pt)) {
            g_overlay.record_cursor = !g_overlay.record_cursor;
            g_overlay.highlight_clicks = g_overlay.record_cursor;
            InvalidateOverlayPaneDirty(pane_idx);
            return 0;
          }
          if (::PtInRect(&g_overlay.mode_snip_btn, pt)) {
            g_overlay.initial_mode = "capture";
            InvalidateOverlayPaneDirty(pane_idx);
            return 0;
          }
          if (::PtInRect(&g_overlay.record_btn, pt)) {
            SettleOverlayRecord(pane, g_overlay.sel,
                                g_overlay.is_full_screen_preset);
            return 0;
          }
        } else {
          if (::PtInRect(&g_overlay.capture_btn, pt)) {
            SettleOverlayCapture(pane, g_overlay.sel);
            return 0;
          }
          if (::PtInRect(&g_overlay.record_btn, pt)) {
            PopulateOverlayMicDevices();
            g_overlay.initial_mode = "record";
            InvalidateOverlayPaneDirty(pane_idx);
            return 0;
          }
          if (::PtInRect(&g_overlay.scroll_btn, pt)) {
            SettleOverlayScroll(pane, g_overlay.sel);
            return 0;
          }
        }
        int grip = HitTestOverlayGrip(g_overlay.sel, pt, pane->dpi_scale);
        if (grip >= 0) {
          g_overlay.active_grip = grip;
          g_overlay.sel_at_start = g_overlay.sel;
          g_overlay.is_full_screen_preset = false;
          g_overlay.mode = InteractiveOverlayState::Mode::kResizing;
          ::SetCapture(hwnd);
          InvalidateOverlayPaneDirty(pane_idx);
          return 0;
        }
        if (::PtInRect(&g_overlay.sel, pt)) {
          g_overlay.sel_at_start = g_overlay.sel;
          g_overlay.is_full_screen_preset = false;
          g_overlay.mode = InteractiveOverlayState::Mode::kMoving;
          ::SetCapture(hwnd);
          InvalidateOverlayPaneDirty(pane_idx);
          return 0;
        }
      }
      g_overlay.active_grip = -1;
      g_overlay.is_full_screen_preset = false;
      g_overlay.sel = {pt.x, pt.y, pt.x, pt.y};
      g_overlay.has_selection = true;
      g_overlay.mode = InteractiveOverlayState::Mode::kDrawing;
      ::SetCapture(hwnd);
      InvalidateOverlayPaneDirty(pane_idx);
      return 0;
    }

    case WM_MOUSEMOVE: {
      if (!pane) return 0;
      POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      if (g_overlay.mode == InteractiveOverlayState::Mode::kIdle &&
          !g_overlay.has_selection && g_overlay.active_pane != pane_idx) {
        int prev_active = g_overlay.active_pane;
        g_overlay.active_pane = pane_idx;
        if (g_overlay.initial_mode == "record") {
          InvalidateOverlayPaneDirty(prev_active);
          InvalidateOverlayPaneDirty(pane_idx);
        }
        return 0;
      }
      if (pane_idx != g_overlay.active_pane) return 0;

      if (g_overlay.mode == InteractiveOverlayState::Mode::kDrawing) {
        g_overlay.sel.left =
            std::clamp((std::min)(g_overlay.drag_start.x, pt.x), LONG{0},
                       static_cast<LONG>(pane->width));
        g_overlay.sel.top =
            std::clamp((std::min)(g_overlay.drag_start.y, pt.y), LONG{0},
                       static_cast<LONG>(pane->height));
        g_overlay.sel.right =
            std::clamp((std::max)(g_overlay.drag_start.x, pt.x), LONG{0},
                       static_cast<LONG>(pane->width));
        g_overlay.sel.bottom =
            std::clamp((std::max)(g_overlay.drag_start.y, pt.y), LONG{0},
                       static_cast<LONG>(pane->height));
        InvalidateOverlayPaneDirty(pane_idx);
      } else if (g_overlay.mode == InteractiveOverlayState::Mode::kResizing &&
                 g_overlay.active_grip >= 0 && g_overlay.active_grip < 8) {
        int dx = pt.x - g_overlay.drag_start.x;
        int dy = pt.y - g_overlay.drag_start.y;
        RECT r = g_overlay.sel_at_start;
        switch (g_overlay.active_grip) {
          case 0:
            r.left += dx;
            r.top += dy;
            break;
          case 1:
            r.top += dy;
            break;
          case 2:
            r.right += dx;
            r.top += dy;
            break;
          case 3:
            r.right += dx;
            break;
          case 4:
            r.right += dx;
            r.bottom += dy;
            break;
          case 5:
            r.bottom += dy;
            break;
          case 6:
            r.left += dx;
            r.bottom += dy;
            break;
          case 7:
            r.left += dx;
            break;
        }
        LONG max_w = static_cast<LONG>(pane->width);
        LONG max_h = static_cast<LONG>(pane->height);
        LONG nl = std::clamp((std::min)(r.left, r.right), LONG{0}, max_w);
        LONG nr = std::clamp((std::max)(r.left, r.right), LONG{0}, max_w);
        LONG nt = std::clamp((std::min)(r.top, r.bottom), LONG{0}, max_h);
        LONG nb = std::clamp((std::max)(r.top, r.bottom), LONG{0}, max_h);
        if (nr - nl < 4) nr = (std::min)(max_w, nl + 4L);
        if (nb - nt < 4) nb = (std::min)(max_h, nt + 4L);
        g_overlay.sel = {nl, nt, nr, nb};
        InvalidateOverlayPaneDirty(pane_idx);
      } else if (g_overlay.mode == InteractiveOverlayState::Mode::kMoving) {
        int dx = pt.x - g_overlay.drag_start.x;
        int dy = pt.y - g_overlay.drag_start.y;
        RECT r = g_overlay.sel_at_start;
        int w = static_cast<int>(r.right - r.left);
        int h = static_cast<int>(r.bottom - r.top);
        int nl = std::clamp(static_cast<int>(r.left) + dx, 0,
                            (std::max)(0, pane->width - w));
        int nt = std::clamp(static_cast<int>(r.top) + dy, 0,
                            (std::max)(0, pane->height - h));
        g_overlay.sel = {static_cast<LONG>(nl), static_cast<LONG>(nt),
                         static_cast<LONG>(nl + w), static_cast<LONG>(nt + h)};
        InvalidateOverlayPaneDirty(pane_idx);
      }
      return 0;
    }

    case WM_LBUTTONUP: {
      if (!pane || pane_idx != g_overlay.active_pane) return 0;
      ::ReleaseCapture();
      if (g_overlay.mode == InteractiveOverlayState::Mode::kDrawing) {
        int w = static_cast<int>(g_overlay.sel.right - g_overlay.sel.left);
        int h = static_cast<int>(g_overlay.sel.bottom - g_overlay.sel.top);
        if (w < 8 || h < 8) {
          g_overlay.sel = {0, 0, pane->width, pane->height};
          g_overlay.has_selection = true;
          g_overlay.is_full_screen_preset = true;
          g_overlay.mode = InteractiveOverlayState::Mode::kAdjusting;
          InvalidateOverlayPaneDirty(pane_idx, true);
          return 0;
        }
        g_overlay.mode = InteractiveOverlayState::Mode::kAdjusting;
        InvalidateOverlayPaneDirty(pane_idx);
      } else if (g_overlay.mode == InteractiveOverlayState::Mode::kMoving ||
                 g_overlay.mode == InteractiveOverlayState::Mode::kResizing) {
        g_overlay.active_grip = -1;
        g_overlay.mode = InteractiveOverlayState::Mode::kAdjusting;
        InvalidateOverlayPaneDirty(pane_idx);
      }
      return 0;
    }

    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC hdc = ::BeginPaint(hwnd, &ps);
      if (!pane) {
        ::EndPaint(hwnd, &ps);
        return 0;
      }

      RECT rc_paint = ps.rcPaint;
      rc_paint.left =
          std::clamp(rc_paint.left, LONG{0}, static_cast<LONG>(pane->width));
      rc_paint.top =
          std::clamp(rc_paint.top, LONG{0}, static_cast<LONG>(pane->height));
      rc_paint.right =
          std::clamp(rc_paint.right, LONG{0}, static_cast<LONG>(pane->width));
      rc_paint.bottom =
          std::clamp(rc_paint.bottom, LONG{0}, static_cast<LONG>(pane->height));
      int dirty_w = static_cast<int>(rc_paint.right - rc_paint.left);
      int dirty_h = static_cast<int>(rc_paint.bottom - rc_paint.top);
      if (dirty_w <= 0 || dirty_h <= 0) {
        ::EndPaint(hwnd, &ps);
        return 0;
      }

      HDC mem_dc = pane->backbuf_dc;
      HBITMAP temp_bmp = nullptr;
      HGDIOBJ temp_old = nullptr;
      if (!mem_dc) {
        mem_dc = ::CreateCompatibleDC(hdc);
        temp_bmp = ::CreateCompatibleBitmap(hdc, pane->width, pane->height);
        temp_old = ::SelectObject(mem_dc, temp_bmp);
      }

      if (pane->dim_dc) {
        ::BitBlt(mem_dc, rc_paint.left, rc_paint.top, dirty_w, dirty_h,
                 pane->dim_dc, rc_paint.left, rc_paint.top, SRCCOPY);
      } else if (pane->scr_dc) {
        ::BitBlt(mem_dc, rc_paint.left, rc_paint.top, dirty_w, dirty_h,
                 pane->scr_dc, rc_paint.left, rc_paint.top, SRCCOPY);
      }

      const bool is_active = (pane_idx == g_overlay.active_pane);
      RECT chrome_bounds = {0, 0, 0, 0};
      bool has_chrome = false;

      if (is_active) {
        ClearOverlayButtonRects();
        HGDIOBJ old_font =
            pane->font_ui ? ::SelectObject(mem_dc, pane->font_ui) : nullptr;
        const double s = pane->dpi_scale;
        const int corner = OverlayScalePx(10, s);

        int sl = 0;
        int st = 0;
        int sr = 0;
        int sb = 0;
        if (g_overlay.has_selection) {
          sl = std::clamp(static_cast<int>(g_overlay.sel.left), 0, pane->width);
          st = std::clamp(static_cast<int>(g_overlay.sel.top), 0, pane->height);
          sr = std::clamp(static_cast<int>(g_overlay.sel.right), 0,
                          pane->width);
          sb = std::clamp(static_cast<int>(g_overlay.sel.bottom), 0,
                          pane->height);
          if (sr > sl && sb > st && pane->scr_dc) {
            RECT sel_rc = {sl, st, sr, sb};
            RECT punch = {};
            if (::IntersectRect(&punch, &sel_rc, &rc_paint)) {
              ::BitBlt(mem_dc, punch.left, punch.top, punch.right - punch.left,
                       punch.bottom - punch.top, pane->scr_dc, punch.left,
                       punch.top, SRCCOPY);
            }
          }
        }

        if (!g_overlay.has_selection && g_overlay.initial_mode == "record") {
          int btn_h = OverlayScalePx(34, s);
          int w_full = OverlayScalePx(104, s);
          int w_1080 = OverlayScalePx(96, s);
          int w_720 = OverlayScalePx(92, s);
          int w_can = OverlayScalePx(76, s);
          int gap = OverlayScalePx(8, s);
          int total_w = w_full + w_1080 + w_720 + w_can + gap * 3;
          int bx =
              (std::max)(OverlayScalePx(12, s), (pane->width - total_w) / 2);
          int by = (std::max)(OverlayScalePx(12, s),
                              pane->height - btn_h - OverlayScalePx(48, s));

          g_overlay.preset_full_btn = {bx, by, bx + w_full, by + btn_h};
          int x2 = bx + w_full + gap;
          g_overlay.preset_1080_btn = {x2, by, x2 + w_1080, by + btn_h};
          int x3 = x2 + w_1080 + gap;
          g_overlay.preset_720_btn = {x3, by, x3 + w_720, by + btn_h};
          int x4 = x3 + w_720 + gap;
          g_overlay.cancel_btn = {x4, by, x4 + w_can, by + btn_h};

          UpdateChromeUnion(&chrome_bounds, &has_chrome,
                            {bx - 4, by - 4, x4 + w_can + 4, by + btn_h + 4});

          DrawRoundedPill(mem_dc, g_overlay.preset_full_btn, RGB(34, 30, 28),
                          RGB(140, 118, 102), L"Full Screen",
                          RGB(255, 255, 255), corner);
          DrawRoundedPill(mem_dc, g_overlay.preset_1080_btn, RGB(34, 30, 28),
                          RGB(140, 118, 102), L"1920x1080", RGB(255, 255, 255),
                          corner);
          DrawRoundedPill(mem_dc, g_overlay.preset_720_btn, RGB(34, 30, 28),
                          RGB(140, 118, 102), L"1280x720", RGB(255, 255, 255),
                          corner);
          DrawRoundedPill(mem_dc, g_overlay.cancel_btn, RGB(50, 32, 32),
                          RGB(185, 70, 70), L"Cancel", RGB(255, 220, 220),
                          corner);
        }

        if (g_overlay.has_selection && sr > sl && sb > st) {
          int stroke_w = (std::max)(2, OverlayScalePx(2, s));
          HPEN pen = ::CreatePen(PS_SOLID, stroke_w, RGB(215, 65, 55));
          HGDIOBJ old_pen = ::SelectObject(mem_dc, pen);
          HGDIOBJ old_brush =
              ::SelectObject(mem_dc, ::GetStockObject(NULL_BRUSH));
          ::Rectangle(mem_dc, sl, st, sr, sb);
          ::SelectObject(mem_dc, old_brush);
          ::SelectObject(mem_dc, old_pen);
          ::DeleteObject(pen);
          UpdateChromeUnion(&chrome_bounds, &has_chrome,
                            {sl - stroke_w - 6, st - stroke_w - 6,
                             sr + stroke_w + 6, sb + stroke_w + 6});

          if (g_overlay.mode == InteractiveOverlayState::Mode::kAdjusting ||
              g_overlay.mode == InteractiveOverlayState::Mode::kResizing) {
            if ((sr - sl) >= 16 && (sb - st) >= 16) {
              POINT pts[8];
              ComputeOverlayGripPoints(RECT{sl, st, sr, sb}, pts);
              int grip_half = (std::max)(4, OverlayScalePx(4, s));
              HBRUSH grip_fill = ::CreateSolidBrush(RGB(255, 255, 255));
              HPEN grip_pen = ::CreatePen(PS_SOLID, 1, RGB(215, 65, 55));
              HGDIOBJ old_gf = ::SelectObject(mem_dc, grip_fill);
              HGDIOBJ old_gp = ::SelectObject(mem_dc, grip_pen);
              for (int i = 0; i < 8; ++i) {
                ::Rectangle(mem_dc, pts[i].x - grip_half, pts[i].y - grip_half,
                            pts[i].x + grip_half + 1,
                            pts[i].y + grip_half + 1);
              }
              ::SelectObject(mem_dc, old_gf);
              ::SelectObject(mem_dc, old_gp);
              ::DeleteObject(grip_fill);
              ::DeleteObject(grip_pen);
            }
          }

          int sel_w = sr - sl;
          int sel_h = sb - st;
          std::wostringstream dim_oss;
          dim_oss << sel_w << L" x " << sel_h;
          if (g_overlay.initial_mode == "record" && g_overlay.record_mic) {
            dim_oss << L"  |  " << GetOverlaySelectedMicLabel();
          }
          std::wstring dim_str = dim_oss.str();
          int pad_edge = OverlayScalePx(8, s);
          int badge_h = OverlayScalePx(22, s);
          int badge_w =
              (std::max)(OverlayScalePx(108, s),
                         static_cast<int>(dim_str.size()) *
                                 OverlayScalePx(8, s) +
                             OverlayScalePx(20, s));
          int badge_x = std::clamp(
              sl, pad_edge,
              (std::max)(pad_edge, pane->width - badge_w - pad_edge));
          int badge_y = (st >= OverlayScalePx(36, s))
                            ? (st - OverlayScalePx(28, s))
                            : (st + pad_edge);
          RECT dim_badge = {badge_x, badge_y, badge_x + badge_w,
                            badge_y + badge_h};
          UpdateChromeUnion(&chrome_bounds, &has_chrome, dim_badge);
          DrawRoundedPill(mem_dc, dim_badge, RGB(28, 22, 18),
                          RGB(111, 78, 55), dim_str, RGB(255, 255, 255),
                          OverlayScalePx(8, s));

          if (g_overlay.mode == InteractiveOverlayState::Mode::kAdjusting ||
              g_overlay.mode == InteractiveOverlayState::Mode::kMoving ||
              g_overlay.mode == InteractiveOverlayState::Mode::kResizing) {
            bool is_full_mon =
                g_overlay.is_full_screen_preset ||
                ((sr - sl) >= pane->width - 8 && (sb - st) >= pane->height - 8);
            if (g_overlay.initial_mode == "record") {
              g_overlay.capture_btn = {0, 0, 0, 0};
              bool has_multi_mic = g_overlay.mic_devices.size() > 1;
              int btn_h = OverlayScalePx(34, s);
              int w_full = OverlayScalePx(44, s);
              int w_1080 = OverlayScalePx(52, s);
              int w_720 = OverlayScalePx(46, s);
              int w_fps = OverlayScalePx(58, s);
              int w_mic = OverlayScalePx(68, s);
              int w_mic_cyc = has_multi_mic ? OverlayScalePx(24, s) : 0;
              // Gene - Dec, 3, 2026: size System Audio and Cursor+Click pills to fit labels
              const std::wstring sys_label = L"System Audio";
              const std::wstring cur_label = L"Cursor+Click";
              SIZE sys_sz = {};
              SIZE cur_sz = {};
              ::GetTextExtentPoint32W(mem_dc, sys_label.c_str(),
                                      static_cast<int>(sys_label.size()),
                                      &sys_sz);
              ::GetTextExtentPoint32W(mem_dc, cur_label.c_str(),
                                      static_cast<int>(cur_label.size()),
                                      &cur_sz);
              int pill_pad = OverlayScalePx(18, s);
              int w_sys = (std::max)(OverlayScalePx(106, s),
                                     static_cast<int>(sys_sz.cx) + pill_pad);
              int w_cur = (std::max)(OverlayScalePx(102, s),
                                     static_cast<int>(cur_sz.cx) + pill_pad);
              int w_snip = OverlayScalePx(48, s);
              int w_rec = OverlayScalePx(64, s);
              int w_can = OverlayScalePx(30, s);
              int gap = OverlayScalePx(5, s);
              int total_w = w_full + w_1080 + w_720 + w_fps + w_mic +
                            (has_multi_mic ? (w_mic_cyc + 2) : 0) + w_sys +
                            w_cur + w_snip + w_rec + w_can + gap * 9;
              int min_bx = pad_edge;
              int max_bx =
                  (std::max)(min_bx, pane->width - total_w - pad_edge);
              int bx = std::clamp((sl + sr - total_w) / 2, min_bx, max_bx);
              int by = is_full_mon
                           ? (std::max)(
                                 OverlayScalePx(12, s),
                                 pane->height - btn_h - OverlayScalePx(68, s))
                           : (sb + OverlayScalePx(10, s));
              if (!is_full_mon &&
                  by + btn_h > pane->height - OverlayScalePx(10, s)) {
                by = (std::max)(OverlayScalePx(10, s),
                                sb - btn_h - OverlayScalePx(14, s));
              }

              int cx = bx;
              g_overlay.tb_full_btn = {cx, by, cx + w_full, by + btn_h};
              cx += w_full + gap;
              g_overlay.tb_1080_btn = {cx, by, cx + w_1080, by + btn_h};
              cx += w_1080 + gap;
              g_overlay.tb_720_btn = {cx, by, cx + w_720, by + btn_h};
              cx += w_720 + gap;
              g_overlay.fps_btn = {cx, by, cx + w_fps, by + btn_h};
              cx += w_fps + gap;
              g_overlay.mic_btn = {cx, by, cx + w_mic, by + btn_h};
              cx += w_mic;
              if (has_multi_mic) {
                cx += 2;
                g_overlay.mic_cycle_btn = {cx, by, cx + w_mic_cyc, by + btn_h};
                cx += w_mic_cyc;
              }
              cx += gap;
              g_overlay.sys_audio_btn = {cx, by, cx + w_sys, by + btn_h};
              cx += w_sys + gap;
              g_overlay.cursor_btn = {cx, by, cx + w_cur, by + btn_h};
              cx += w_cur + gap;
              g_overlay.mode_snip_btn = {cx, by, cx + w_snip, by + btn_h};
              cx += w_snip + gap;
              g_overlay.record_btn = {cx, by, cx + w_rec, by + btn_h};
              cx += w_rec + gap;
              g_overlay.cancel_btn = {cx, by, cx + w_can, by + btn_h};

              UpdateChromeUnion(
                  &chrome_bounds, &has_chrome,
                  {bx - 6, by - 6, cx + w_can + 6, by + btn_h + 6});

              DrawRoundedPill(
                  mem_dc, g_overlay.tb_full_btn,
                  g_overlay.is_full_screen_preset ? RGB(111, 78, 55)
                                                  : RGB(38, 32, 28),
                  RGB(120, 100, 86), L"Full", RGB(255, 255, 255), corner);
              DrawRoundedPill(mem_dc, g_overlay.tb_1080_btn, RGB(38, 32, 28),
                              RGB(120, 100, 86), L"1080p", RGB(255, 255, 255),
                              corner);
              DrawRoundedPill(mem_dc, g_overlay.tb_720_btn, RGB(38, 32, 28),
                              RGB(120, 100, 86), L"720p", RGB(255, 255, 255),
                              corner);
              DrawRoundedPill(
                  mem_dc, g_overlay.fps_btn, RGB(38, 32, 28), RGB(120, 100, 86),
                  g_overlay.selected_fps == 60 ? L"60fps" : L"30fps",
                  RGB(255, 255, 255), corner);
              DrawRoundedPill(
                  mem_dc, g_overlay.mic_btn,
                  g_overlay.record_mic ? RGB(46, 105, 62) : RGB(38, 32, 28),
                  RGB(120, 100, 86),
                  g_overlay.record_mic ? L"Mic On" : L"Mic Off",
                  RGB(255, 255, 255), corner);
              if (has_multi_mic) {
                DrawRoundedPill(mem_dc, g_overlay.mic_cycle_btn,
                                RGB(48, 40, 35), RGB(120, 100, 86), L"v",
                                RGB(255, 255, 255), corner);
              }
              DrawRoundedPill(
                  mem_dc, g_overlay.sys_audio_btn,
                  g_overlay.record_sys_audio ? RGB(46, 105, 62)
                                             : RGB(38, 32, 28),
                  g_overlay.record_sys_audio ? RGB(96, 175, 114)
                                             : RGB(120, 100, 86),
                  sys_label,
                  g_overlay.record_sys_audio ? RGB(255, 255, 255)
                                             : RGB(170, 160, 152),
                  corner);
              DrawRoundedPill(
                  mem_dc, g_overlay.cursor_btn,
                  g_overlay.record_cursor ? RGB(46, 105, 62) : RGB(38, 32, 28),
                  g_overlay.record_cursor ? RGB(96, 175, 114)
                                          : RGB(120, 100, 86),
                  cur_label,
                  g_overlay.record_cursor ? RGB(255, 255, 255)
                                          : RGB(170, 160, 152),
                  corner);
              DrawRoundedPill(mem_dc, g_overlay.mode_snip_btn, RGB(58, 46, 38),
                              RGB(130, 105, 88), L"Snip", RGB(240, 232, 224),
                              corner);
              DrawRoundedPill(mem_dc, g_overlay.record_btn, RGB(205, 42, 42),
                              RGB(240, 90, 90), L"Rec", RGB(255, 255, 255),
                              corner);
              DrawRoundedPill(mem_dc, g_overlay.cancel_btn, RGB(35, 25, 18),
                              RGB(110, 90, 78), L"X", RGB(255, 255, 255),
                              corner);
            } else {
              bool scroll_mode = (g_overlay.initial_mode == "scrolling");
              int btn_h = OverlayScalePx(30, s);
              int cap_w = OverlayScalePx(88, s);
              int rec_w = OverlayScalePx(78, s);
              int scr_w = OverlayScalePx(scroll_mode ? 104 : 78, s);
              int can_w = OverlayScalePx(32, s);
              int gap = OverlayScalePx(6, s);
              int total_w = cap_w + gap + rec_w + gap + scr_w + gap + can_w;
              int min_bx = pad_edge;
              int max_bx =
                  (std::max)(min_bx, pane->width - total_w - pad_edge);
              int bx = 0;
              int by = 0;
              if (is_full_mon) {
                bx = std::clamp((pane->width - total_w) / 2, min_bx, max_bx);
                by = (std::max)(OverlayScalePx(12, s),
                                pane->height - btn_h - OverlayScalePx(68, s));
              } else {
                bx = std::clamp(sr - total_w, min_bx, max_bx);
                by = sb + pad_edge;
                if (by + btn_h > pane->height - pad_edge) {
                  by = (std::max)(pad_edge, st - btn_h - pad_edge);
                }
              }

              int tray_px = OverlayScalePx(10, s);
              int tray_py = OverlayScalePx(6, s);
              RECT tray = {bx - tray_px, by - tray_py, bx + total_w + tray_px,
                           by + btn_h + tray_py};
              UpdateChromeUnion(&chrome_bounds, &has_chrome, tray);
              if (is_full_mon) {
                DrawRoundedPill(mem_dc, tray, RGB(24, 18, 14),
                                RGB(110, 90, 78), L"", RGB(255, 255, 255),
                                corner);
              }

              if (scroll_mode) {
                g_overlay.scroll_btn = {bx, by, bx + scr_w, by + btn_h};
                g_overlay.capture_btn = {bx + scr_w + gap, by,
                                         bx + scr_w + gap + cap_w, by + btn_h};
                g_overlay.record_btn = {
                    bx + scr_w + gap + cap_w + gap, by,
                    bx + scr_w + gap + cap_w + gap + rec_w, by + btn_h};
                g_overlay.cancel_btn = {
                    bx + scr_w + gap + cap_w + gap + rec_w + gap, by,
                    bx + total_w, by + btn_h};

                DrawRoundedPill(mem_dc, g_overlay.scroll_btn, RGB(111, 78, 55),
                                RGB(190, 148, 110), L"Start Scroll",
                                RGB(255, 255, 255), corner);
                DrawRoundedPill(mem_dc, g_overlay.capture_btn, RGB(58, 48, 41),
                                RGB(160, 122, 92), L"Capture",
                                RGB(255, 255, 255), corner);
                DrawRoundedPill(mem_dc, g_overlay.record_btn, RGB(185, 45, 45),
                                RGB(230, 85, 85), L"Video", RGB(255, 255, 255),
                                corner);
                DrawRoundedPill(mem_dc, g_overlay.cancel_btn, RGB(35, 25, 18),
                                RGB(110, 90, 78), L"X", RGB(255, 255, 255),
                                corner);
              } else {
                g_overlay.capture_btn = {bx, by, bx + cap_w, by + btn_h};
                g_overlay.record_btn = {bx + cap_w + gap, by,
                                        bx + cap_w + gap + rec_w, by + btn_h};
                g_overlay.scroll_btn = {
                    bx + cap_w + gap + rec_w + gap, by,
                    bx + cap_w + gap + rec_w + gap + scr_w, by + btn_h};
                g_overlay.cancel_btn = {
                    bx + cap_w + gap + rec_w + gap + scr_w + gap, by,
                    bx + total_w, by + btn_h};

                DrawRoundedPill(mem_dc, g_overlay.capture_btn, RGB(111, 78, 55),
                                RGB(160, 122, 92), L"Capture",
                                RGB(255, 255, 255), corner);
                DrawRoundedPill(mem_dc, g_overlay.record_btn, RGB(185, 45, 45),
                                RGB(230, 85, 85), L"Video", RGB(255, 255, 255),
                                corner);
                DrawRoundedPill(mem_dc, g_overlay.scroll_btn, RGB(58, 48, 41),
                                RGB(160, 122, 92), L"Scroll",
                                RGB(255, 255, 255), corner);
                DrawRoundedPill(mem_dc, g_overlay.cancel_btn, RGB(35, 25, 18),
                                RGB(110, 90, 78), L"X", RGB(255, 255, 255),
                                corner);
              }
            }
          }
        }

        if (old_font) {
          ::SelectObject(mem_dc, old_font);
        }
      }

      pane->has_last_chrome = has_chrome;
      pane->last_chrome_bounds = chrome_bounds;

      ::BitBlt(hdc, rc_paint.left, rc_paint.top, dirty_w, dirty_h, mem_dc,
               rc_paint.left, rc_paint.top, SRCCOPY);
      if (temp_bmp) {
        ::SelectObject(mem_dc, temp_old);
        ::DeleteObject(temp_bmp);
        ::DeleteDC(mem_dc);
      }
      ::EndPaint(hwnd, &ps);
      return 0;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

}  // namespace

void InvalidateActiveOverlayWindows() {
  if (!g_overlay_active.load()) return;
  InvalidateOverlayPaneDirty(g_overlay.active_pane, true);
}

void CloseInteractiveOverlay() {
  g_overlay_active.store(false);
  UninstallOverlayKeyboardHook();
  for (auto& pane : g_overlay.panes) {
    pane.CleanupResources();
  }
  g_overlay.panes.clear();
  g_overlay.active_pane = 0;
  g_overlay.mic_devices.clear();
}

void StartWin32InteractiveOverlay(
    const std::wstring& target_path, const std::string& initial_mode,
    int initial_fps, bool initial_record_mic,
    const std::string& initial_mic_id, bool initial_sys_audio,
    bool initial_cursor, bool initial_clicks, bool keep_main_window_hidden,
    std::unique_ptr<CaptureMethodResult> result) {
  RecordCrashBreadcrumb("StartWin32InteractiveOverlay:enter");
  if (g_overlay.pending_result && !g_overlay.settled) {
    FinishOverlayCancelled();
  } else {
    CloseInteractiveOverlay();
  }

  g_overlay = InteractiveOverlayState{};
  g_overlay.target_path = target_path;
  g_overlay.initial_mode = initial_mode;
  g_overlay.selected_fps = (initial_fps == 30) ? 30 : 60;
  g_overlay.record_mic = initial_record_mic;
  g_overlay.mic_device_id = initial_mic_id;
  g_overlay.record_sys_audio = initial_sys_audio;
  g_overlay.record_cursor = initial_cursor;
  g_overlay.highlight_clicks = initial_clicks;
  g_overlay.keep_main_window_hidden = keep_main_window_hidden;
  g_overlay.pending_result = std::move(result);

  if (initial_mode == "record") {
    PopulateOverlayMicDevices();
  }

  std::vector<CapturedMonitorFrame> monitors;
  if (!ConsumePrecaptureMonitors(&monitors)) {
    if (!CaptureAllMonitorsFast(&monitors) || monitors.empty()) {
      FinishOverlayCancelled();
      return;
    }
  }

  POINT cursor_pt = {};
  if (!::GetCursorPos(&cursor_pt)) {
    cursor_pt.x = 0;
    cursor_pt.y = 0;
  }

  static const wchar_t* kOverlayClass = L"SnipSnapOverlayMonitorClass";
  static bool registered = false;
  if (!registered) {
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(WNDCLASSEXW);
    wc.lpfnWndProc = OverlayWndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.hCursor = ::LoadCursor(nullptr, IDC_CROSS);
    wc.hbrBackground = nullptr;
    wc.lpszClassName = kOverlayClass;
    ::RegisterClassExW(&wc);
    registered = true;
  }

  HDC screen_dc = ::GetDC(nullptr);
  if (!screen_dc) {
    FinishOverlayCancelled();
    return;
  }

  int cursor_pane_idx = 0;
  g_overlay.panes.reserve(monitors.size());
  for (size_t i = 0; i < monitors.size(); ++i) {
    const auto& mon = monitors[i];
    if (mon.width <= 0 || mon.height <= 0 || mon.bgra.empty()) continue;

    OverlayMonitorPane pane;
    pane.hmon = mon.hmon;
    pane.screen_rect = mon.monitor_rect;
    pane.width = mon.width;
    pane.height = mon.height;
    pane.dpi_scale =
        std::clamp(static_cast<double>(mon.dpi) / 96.0, 1.0, 3.0);

    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = pane.width;
    bmi.bmiHeader.biHeight = -pane.height;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* raw_bits = nullptr;
    pane.screen_bitmap = ::CreateDIBSection(
        screen_dc, &bmi, DIB_RGB_COLORS, &raw_bits, nullptr, 0);
    if (!pane.screen_bitmap || !raw_bits) {
      pane.CleanupResources();
      continue;
    }
    pane.screen_bits = static_cast<uint8_t*>(raw_bits);
    size_t copy_bytes = (std::min)(
        mon.bgra.size(),
        static_cast<size_t>(pane.width) * static_cast<size_t>(pane.height) * 4);
    std::memcpy(pane.screen_bits, mon.bgra.data(), copy_bytes);

    void* dim_raw = nullptr;
    pane.dim_bitmap = ::CreateDIBSection(
        screen_dc, &bmi, DIB_RGB_COLORS, &dim_raw, nullptr, 0);
    if (pane.dim_bitmap && dim_raw) {
      int stride = pane.width * 4;
      snipsnap_dim_bgra(pane.screen_bits, static_cast<uint8_t*>(dim_raw),
                        pane.width, pane.height, stride, stride, 160);
    }

    pane.scr_dc = ::CreateCompatibleDC(screen_dc);
    if (pane.scr_dc) {
      pane.scr_old_bmp = ::SelectObject(pane.scr_dc, pane.screen_bitmap);
    }
    pane.dim_dc = ::CreateCompatibleDC(screen_dc);
    if (pane.dim_dc && pane.dim_bitmap) {
      pane.dim_old_bmp = ::SelectObject(pane.dim_dc, pane.dim_bitmap);
    }
    pane.backbuf_dc = ::CreateCompatibleDC(screen_dc);
    pane.backbuf_bitmap =
        ::CreateCompatibleBitmap(screen_dc, pane.width, pane.height);
    if (pane.backbuf_dc && pane.backbuf_bitmap) {
      pane.backbuf_old_bmp =
          ::SelectObject(pane.backbuf_dc, pane.backbuf_bitmap);
    }

    pane.font_ui = ::CreateFontW(
        -OverlayScalePx(13, pane.dpi_scale), 0, 0, 0, FW_SEMIBOLD, FALSE,
        FALSE, FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    pane.font_bold = ::CreateFontW(
        -OverlayScalePx(14, pane.dpi_scale), 0, 0, 0, FW_BOLD, FALSE, FALSE,
        FALSE, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");

    int pane_index = static_cast<int>(g_overlay.panes.size());
    if (::PtInRect(&pane.screen_rect, cursor_pt)) {
      cursor_pane_idx = pane_index;
    }

    pane.hwnd = ::CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW, kOverlayClass, L"SnipSnap Capture",
        WS_POPUP, static_cast<int>(pane.screen_rect.left),
        static_cast<int>(pane.screen_rect.top), pane.width, pane.height,
        nullptr, nullptr, ::GetModuleHandleW(nullptr),
        reinterpret_cast<LPVOID>(static_cast<intptr_t>(pane_index)));
    if (!pane.hwnd) {
      pane.CleanupResources();
      continue;
    }
    g_overlay.panes.push_back(std::move(pane));
  }

  ::ReleaseDC(nullptr, screen_dc);

  if (g_overlay.panes.empty()) {
    FinishOverlayCancelled();
    return;
  }

  g_overlay.active_pane = std::clamp(
      cursor_pane_idx, 0, static_cast<int>(g_overlay.panes.size()) - 1);
  g_overlay_active.store(true);

  HWND primary_hwnd =
      g_overlay.panes[static_cast<size_t>(g_overlay.active_pane)].hwnd;
  g_overlay_primary_hwnd.store(primary_hwnd);
  g_overlay_hook_active.store(true);
  g_overlay.key_hook = ::SetWindowsHookExW(
      WH_KEYBOARD_LL, OverlayLowLevelKeyboardProc, ::GetModuleHandleW(nullptr),
      0);

  for (auto& pane : g_overlay.panes) {
    ::ShowWindow(pane.hwnd, SW_SHOWNOACTIVATE);
  }
  ForceForegroundWindow(primary_hwnd);
  RecordCrashBreadcrumb("StartWin32InteractiveOverlay:shown");
}

}  // namespace snipsnap_win
