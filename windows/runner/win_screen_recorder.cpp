// Gene - Dec, 26, 2026: extracted Windows Media Foundation H.264 screen and area recorder from capture_handler.cpp
#include "win_screen_recorder.h"
#include "win_interactive_overlay.h"

#include <windows.h>
#include <windowsx.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <wrl/client.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <deque>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "crash_reporter.h"
#include "dxgi_capture.h"
#include "snipsnap_core.h"
#include "video_studio_exporter.h"
#include "webcam_recorder.h"

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace snipsnap_win {

using Microsoft::WRL::ComPtr;

ComPtr<IMFAttributes> CreateHardwareMfAttributes(bool enable_video_proc) {
  ComPtr<IMFAttributes> attrs;
  if (SUCCEEDED(::MFCreateAttributes(&attrs, enable_video_proc ? 2 : 1)) &&
      attrs) {
    attrs->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE);
    if (enable_video_proc) {
      attrs->SetUINT32(MF_SOURCE_READER_ENABLE_ADVANCED_VIDEO_PROCESSING, TRUE);
    }
  }
  return attrs;
}

namespace {

bool CaptureScreenRectBgraWithCursor(
    int x, int y, int width, int height, bool draw_cursor,
    std::vector<uint8_t>* out_bgra,
    PersistentGdiRectGrabber* gdi_scratch = nullptr) {
  return CaptureRectFast(x, y, width, height, draw_cursor, true, gdi_scratch,
                         out_bgra);
}

struct ClickPulse {
  int screen_x = 0;
  int screen_y = 0;
  std::chrono::steady_clock::time_point started_at;
  bool right_button = false;
};

void CompositeClickPulsesOntoBgra(std::vector<uint8_t>* bgra, int rec_x,
                                 int rec_y, int w, int h,
                                 const std::vector<ClickPulse>& pulses,
                                 std::chrono::steady_clock::time_point now) {
  if (!bgra || w <= 0 || h <= 0 ||
      bgra->size() < static_cast<size_t>(w) * static_cast<size_t>(h) * 4) {
    return;
  }
  for (const auto& pulse : pulses) {
    auto age_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                      now - pulse.started_at)
                      .count();
    if (age_ms < 0 || age_ms > 360) continue;
    float progress = static_cast<float>(age_ms) / 360.0f;
    int cx = pulse.screen_x - rec_x;
    int cy = pulse.screen_y - rec_y;
    snipsnap_composite_click_ring_bgra(
        bgra->data(), static_cast<int32_t>(w), static_cast<int32_t>(h),
        static_cast<int32_t>(w * 4), static_cast<int32_t>(cx),
        static_cast<int32_t>(cy), progress, pulse.right_button);
  }
}

struct WasapiCaptureStream {
  ComPtr<IMMDevice> device;
  ComPtr<IAudioClient> client;
  ComPtr<IAudioCaptureClient> capture;
  UINT32 sample_rate = 48000;
  UINT32 channels = 2;
  UINT32 bits_per_sample = 32;
  bool is_float = true;
  bool started = false;
  double resample_phase = 0.0;
  std::vector<float> tmp_out;

  ~WasapiCaptureStream() { Close(); }

  void Close() {
    if (client && started) {
      client->Stop();
    }
    started = false;
    capture.Reset();
    client.Reset();
    device.Reset();
  }

  bool Open(bool loopback, const std::wstring& device_id) {
    Close();
    ComPtr<IMMDeviceEnumerator> enumerator;
    HRESULT hr = ::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                    CLSCTX_ALL, IID_PPV_ARGS(&enumerator));
    if (FAILED(hr) || !enumerator) return false;

    if (loopback) {
      hr = enumerator->GetDefaultAudioEndpoint(eRender, eConsole, &device);
    } else if (!device_id.empty()) {
      hr = enumerator->GetDevice(device_id.c_str(), &device);
      if (FAILED(hr)) {
        hr = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
      }
    } else {
      hr = enumerator->GetDefaultAudioEndpoint(eCapture, eConsole, &device);
    }
    if (FAILED(hr) || !device) return false;

    hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                          reinterpret_cast<void**>(client.GetAddressOf()));
    if (FAILED(hr) || !client) return false;

    WAVEFORMATEX* mix_fmt = nullptr;
    hr = client->GetMixFormat(&mix_fmt);
    if (FAILED(hr) || !mix_fmt) return false;

    sample_rate = mix_fmt->nSamplesPerSec;
    channels = (std::max)(static_cast<UINT32>(1),
                          static_cast<UINT32>(mix_fmt->nChannels));
    bits_per_sample = mix_fmt->wBitsPerSample;
    is_float = false;
    if (mix_fmt->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) {
      is_float = true;
    } else if (mix_fmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE &&
               mix_fmt->cbSize >= 22) {
      const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(mix_fmt);
      static const GUID kFloatSub = {
          0x00000003,
          0x0000,
          0x0010,
          {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
      if (std::memcmp(&ext->SubFormat, &kFloatSub, sizeof(GUID)) == 0) {
        is_float = true;
      }
    }

    DWORD flags = loopback ? AUDCLNT_STREAMFLAGS_LOOPBACK : 0;
    hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, 2000000, 0,
                            mix_fmt, nullptr);
    ::CoTaskMemFree(mix_fmt);
    if (FAILED(hr)) {
      Close();
      return false;
    }

    hr = client->GetService(IID_PPV_ARGS(&capture));
    if (FAILED(hr) || !capture) {
      Close();
      return false;
    }

    hr = client->Start();
    if (FAILED(hr)) {
      Close();
      return false;
    }
    started = true;
    resample_phase = 0.0;
    return true;
  }

  void Drain48kStereo(std::deque<float>* out_stereo, bool discard) {
    if (!started || !capture) return;
    UINT32 packet_frames = 0;
    while (SUCCEEDED(capture->GetNextPacketSize(&packet_frames)) &&
           packet_frames > 0) {
      BYTE* data = nullptr;
      UINT32 num_frames = 0;
      DWORD flags = 0;
      HRESULT hr =
          capture->GetBuffer(&data, &num_frames, &flags, nullptr, nullptr);
      if (FAILED(hr)) break;

      if (!discard && out_stereo && num_frames > 0 && sample_rate > 0) {
        bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0 || !data;
        if (silent) {
          double step = static_cast<double>(sample_rate) / 48000.0;
          double total = static_cast<double>(num_frames);
          while (resample_phase < total) {
            out_stereo->push_back(0.0f);
            out_stereo->push_back(0.0f);
            resample_phase += step;
          }
          resample_phase -= total;
        } else {
          uint32_t frame_bytes = channels * (bits_per_sample / 8U);
          size_t src_len = static_cast<size_t>(num_frames) * frame_bytes;
          size_t max_out =
              (static_cast<size_t>(num_frames) * 48000ULL / sample_rate + 8) *
              2;
          if (tmp_out.size() < max_out) {
            tmp_out.resize(max_out);
          }
          size_t written = 0;
          if (snipsnap_pcm_to_f32_stereo_48k(
                  data, src_len, num_frames, channels, bits_per_sample,
                  is_float, sample_rate, &resample_phase, tmp_out.data(),
                  tmp_out.size(), &written) &&
              written > 0) {
            out_stereo->insert(out_stereo->end(), tmp_out.data(),
                               tmp_out.data() + written);
          }
        }
      } else if (discard) {
        resample_phase = 0.0;
      }
      capture->ReleaseBuffer(num_frames);
    }
  }
};

// Gene - Dec, 26, 2026: check focused control for ES_PASSWORD and format shortcut/special keys
bool IsPasswordFieldFocused() {
  GUITHREADINFO gti = {};
  gti.cbSize = sizeof(GUITHREADINFO);
  if (!::GetGUIThreadInfo(0, &gti) || !gti.hwndFocus) {
    return false;
  }
  LONG style = ::GetWindowLongW(gti.hwndFocus, GWL_STYLE);
  return (style & ES_PASSWORD) != 0;
}

std::string FormatRecordedVirtualKey(UINT vk, bool has_primary_mod) {
  switch (vk) {
    case VK_RETURN:
      return "Enter";
    case VK_ESCAPE:
      return "Esc";
    case VK_TAB:
      return "Tab";
    case VK_BACK:
      return "Backspace";
    case VK_DELETE:
      return "Delete";
    case VK_SPACE:
      return "Space";
    case VK_LEFT:
      return "Left";
    case VK_RIGHT:
      return "Right";
    case VK_UP:
      return "Up";
    case VK_DOWN:
      return "Down";
    case VK_HOME:
      return "Home";
    case VK_END:
      return "End";
    case VK_PRIOR:
      return "PgUp";
    case VK_NEXT:
      return "PgDn";
    case VK_INSERT:
      return "Insert";
    default:
      break;
  }
  if (vk >= static_cast<UINT>(VK_F1) && vk <= static_cast<UINT>(VK_F12)) {
    return "F" + std::to_string(vk - static_cast<UINT>(VK_F1) + 1U);
  }
  // Never record plain typing keys without Ctrl/Alt/Win (even with Shift).
  if (!has_primary_mod) {
    return std::string();
  }
  if (vk >= static_cast<UINT>('A') && vk <= static_cast<UINT>('Z')) {
    return std::string(1, static_cast<char>(vk));
  }
  if (vk >= static_cast<UINT>('0') && vk <= static_cast<UINT>('9')) {
    return std::string(1, static_cast<char>(vk));
  }
  if (vk >= static_cast<UINT>(VK_NUMPAD0) &&
      vk <= static_cast<UINT>(VK_NUMPAD9)) {
    return std::string(
        1, static_cast<char>('0' + (vk - static_cast<UINT>(VK_NUMPAD0))));
  }
  UINT mapped = ::MapVirtualKeyW(vk, MAPVK_VK_TO_CHAR) & 0x7FFFU;
  if (mapped >= 0x21U && mapped <= 0x7EU) {
    char ch = static_cast<char>(mapped);
    if (ch >= 'a' && ch <= 'z') {
      ch = static_cast<char>(ch - 'a' + 'A');
    }
    return std::string(1, ch);
  }
  return std::string();
}

bool ShouldSkipKeyPollVk(UINT vk) {
  if (vk < 0x08 || vk > 0xFE) return true;
  switch (vk) {
    case VK_SHIFT:
    case VK_CONTROL:
    case VK_MENU:
    case VK_LSHIFT:
    case VK_RSHIFT:
    case VK_LCONTROL:
    case VK_RCONTROL:
    case VK_LMENU:
    case VK_RMENU:
    case VK_LWIN:
    case VK_RWIN:
    case VK_CAPITAL:
    case VK_NUMLOCK:
    case VK_SCROLL:
    case VK_PAUSE:
    case VK_APPS:
    case VK_PACKET:
      return true;
    default:
      return false;
  }
}

struct WinScreenRecorder {
  std::atomic<bool> active{false};
  std::atomic<bool> stopping{false};
  std::atomic<bool> paused{false};
  std::atomic<bool> cancelled{false};
  std::atomic<bool> wrote_valid_video{false};
  // Gene - Dec, 02, 2026: Track Media Foundation encoder initialization failure so worker triggers UI teardown and error notification.
  std::atomic<bool> init_failed{false};
  std::atomic<bool> mic_muted{false};
  std::atomic<int> countdown_remaining{0};
  std::atomic<int64_t> elapsed_ms{0};
  std::atomic<bool> actual_has_audio{false};
  std::mutex join_mutex;
  std::thread worker;
  std::thread hud_thread;
  std::mutex hud_mutex;
  // Gene - Dec, 02, 2026: Guard against CloseRecordingHudWindow racing LaunchRecordingHudWindow before hwnd is published.
  bool hud_close_requested = false;
  HWND hud_hwnd = nullptr;
  HWND guide_hwnd = nullptr;
  HHOOK countdown_hook = nullptr;
  HFONT hud_font = nullptr;
  HFONT hud_big_font = nullptr;
  HFONT hud_hint_font = nullptr;
  double hud_dpi_scale = 1.0;
  std::wstring target_path;
  std::wstring thumbnail_path;
  std::string mic_device_id;
  int rec_x = 0;
  int rec_y = 0;
  int rec_w = 0;
  int rec_h = 0;
  int hud_mon_x = 0;
  int hud_mon_y = 0;
  int hud_mon_w = 1920;
  int hud_mon_h = 1080;
  int fps = 60;
  bool record_audio = false;
  bool record_system_audio = true;
  bool record_cursor = true;
  bool highlight_clicks = true;
  // Gene - Dec, 26, 2026: store opt-in keystroke toggle, studio input events, and optional webcam recorder
  bool record_keystrokes = false;
  std::mutex events_mutex;
  std::vector<StudioClickEvent> recorded_clicks;
  std::vector<StudioKeystrokeEvent> recorded_keystrokes;
  std::unique_ptr<WinWebcamRecorder> webcam_recorder;

  RECT pause_btn = {0, 0, 0, 0};
  RECT stop_btn = {0, 0, 0, 0};
  RECT restart_btn = {0, 0, 0, 0};
  RECT mute_btn = {0, 0, 0, 0};
  RECT cancel_btn = {0, 0, 0, 0};
  bool hud_dragging = false;
  POINT hud_drag_offset = {0, 0};
  bool hud_in_countdown_mode = false;
};

WinScreenRecorder g_recorder;
std::atomic<bool> g_recorder_countdown_hook_active{false};

LRESULT CALLBACK CountdownLowLevelKeyboardProc(int nCode, WPARAM wparam,
                                                 LPARAM lparam) {
  if (nCode == HC_ACTION &&
      g_recorder_countdown_hook_active.load(std::memory_order_acquire) &&
      g_recorder.countdown_remaining.load(std::memory_order_acquire) > 0 &&
      (wparam == WM_KEYDOWN || wparam == WM_SYSKEYDOWN)) {
    const auto* kbd = reinterpret_cast<const KBDLLHOOKSTRUCT*>(lparam);
    if (kbd && kbd->vkCode == VK_ESCAPE) {
      g_recorder_countdown_hook_active.store(false, std::memory_order_release);
      PostToPlatformThread(
          []() { StopWinRecordingSession(true, nullptr, true); });
      return 1;
    }
  }
  return ::CallNextHookEx(nullptr, nCode, wparam, lparam);
}

void RefreshRecordingHudWindow() {
  std::lock_guard<std::mutex> lock(g_recorder.hud_mutex);
  if (g_recorder.hud_hwnd && ::IsWindow(g_recorder.hud_hwnd)) {
    ::InvalidateRect(g_recorder.hud_hwnd, nullptr, FALSE);
  }
  if (g_recorder.guide_hwnd && ::IsWindow(g_recorder.guide_hwnd)) {
    ::InvalidateRect(g_recorder.guide_hwnd, nullptr, FALSE);
  }
}

void CloseRecordingHudWindow() {
  g_recorder_countdown_hook_active.store(false, std::memory_order_release);
  HWND hwnd_to_close = nullptr;
  HWND guide_to_close = nullptr;
  {
    std::lock_guard<std::mutex> lock(g_recorder.hud_mutex);
    g_recorder.hud_close_requested = true;
    hwnd_to_close = g_recorder.hud_hwnd;
    guide_to_close = g_recorder.guide_hwnd;
  }
  if (guide_to_close && ::IsWindow(guide_to_close)) {
    ::PostMessageW(guide_to_close, WM_CLOSE, 0, 0);
  }
  if (hwnd_to_close && ::IsWindow(hwnd_to_close)) {
    ::PostMessageW(hwnd_to_close, WM_CLOSE, 0, 0);
  }
  if (g_recorder.hud_thread.joinable()) {
    g_recorder.hud_thread.join();
  }
}

LRESULT CALLBACK RecordingGuideWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                       LPARAM lparam) {
  switch (msg) {
    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC hdc = ::BeginPaint(hwnd, &ps);
      RECT client = {};
      ::GetClientRect(hwnd, &client);
      // Black interior becomes fully click-through transparent via LWA_COLORKEY.
      HBRUSH black_br = ::CreateSolidBrush(RGB(0, 0, 0));
      ::FillRect(hdc, &client, black_br);
      ::DeleteObject(black_br);

      COLORREF stroke = RGB(240, 68, 56);
      if (g_recorder.countdown_remaining.load() > 0 ||
          g_recorder.paused.load()) {
        stroke = RGB(245, 185, 66);
      }
      int pen_w = (std::max)(2, OverlayScalePx(2, g_recorder.hud_dpi_scale));
      HPEN pen = ::CreatePen(PS_SOLID, pen_w, stroke);
      HGDIOBJ old_pen = ::SelectObject(hdc, pen);
      HGDIOBJ old_br = ::SelectObject(hdc, ::GetStockObject(NULL_BRUSH));
      ::Rectangle(hdc, pen_w / 2, pen_w / 2, client.right - pen_w / 2,
                  client.bottom - pen_w / 2);
      ::SelectObject(hdc, old_br);
      ::SelectObject(hdc, old_pen);
      ::DeleteObject(pen);
      ::EndPaint(hwnd, &ps);
      return 0;
    }

    case WM_CLOSE:
      ::DestroyWindow(hwnd);
      return 0;

    case WM_DESTROY: {
      std::lock_guard<std::mutex> lock(g_recorder.hud_mutex);
      g_recorder.guide_hwnd = nullptr;
      return 0;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

LRESULT CALLBACK RecordingHudWndProc(HWND hwnd, UINT msg, WPARAM wparam,
                                     LPARAM lparam) {
  constexpr UINT_PTR kHudTimerId = 101;
  switch (msg) {
    case WM_CREATE:
      ::SetTimer(hwnd, kHudTimerId, 120, nullptr);
      return 0;

    case WM_KEYDOWN: {
      if (wparam == VK_ESCAPE) {
        PostToPlatformThread(
            []() { StopWinRecordingSession(true, nullptr, true); });
        return 0;
      }
      break;
    }

    case WM_TIMER: {
      if (wparam == kHudTimerId) {
        int rem = g_recorder.countdown_remaining.load();
        bool want_countdown = rem > 0;
        if (!want_countdown && g_recorder.countdown_hook) {
          g_recorder_countdown_hook_active.store(false,
                                                 std::memory_order_release);
          ::UnhookWindowsHookEx(g_recorder.countdown_hook);
          g_recorder.countdown_hook = nullptr;
        }
        if (want_countdown != g_recorder.hud_in_countdown_mode) {
          g_recorder.hud_in_countdown_mode = want_countdown;
          double s = g_recorder.hud_dpi_scale;
          int mx = g_recorder.hud_mon_x;
          int my = g_recorder.hud_mon_y;
          int mw = (std::max)(320, g_recorder.hud_mon_w);
          int mh = (std::max)(240, g_recorder.hud_mon_h);
          if (want_countdown) {
            int cw = OverlayScalePx(168, s);
            int ch = OverlayScalePx(172, s);
            ::SetWindowPos(hwnd, HWND_TOPMOST, mx + (mw - cw) / 2,
                           my + (mh - ch) / 2, cw, ch,
                           SWP_NOACTIVATE | SWP_SHOWWINDOW);
          } else {
            int base_pw = g_recorder.record_audio ? 386 : 324;
            int pw = OverlayScalePx(base_pw, s);
            int ph = OverlayScalePx(48, s);
            int py = my + OverlayScalePx(24, s);
            ::SetWindowPos(hwnd, HWND_TOPMOST, mx + (mw - pw) / 2, py, pw, ph,
                           SWP_NOACTIVATE | SWP_SHOWWINDOW);
          }
          HWND guide = nullptr;
          {
            std::lock_guard<std::mutex> lock(g_recorder.hud_mutex);
            guide = g_recorder.guide_hwnd;
          }
          if (guide && ::IsWindow(guide)) {
            ::InvalidateRect(guide, nullptr, FALSE);
          }
        }
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_LBUTTONDOWN: {
      if (g_recorder.countdown_remaining.load() > 0) {
        PostToPlatformThread(
            []() { StopWinRecordingSession(true, nullptr, true); });
        return 0;
      }
      POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      if (::PtInRect(&g_recorder.pause_btn, pt)) {
        bool now_paused = !g_recorder.paused.load();
        g_recorder.paused.store(now_paused);
        RefreshRecordingHudWindow();
        EncodableMap args;
        args[EncodableValue("isPaused")] = EncodableValue(now_paused);
        InvokeDartMethod("onRecordingStateChanged", EncodableValue(args));
        return 0;
      }
      if (::PtInRect(&g_recorder.stop_btn, pt)) {
        PostToPlatformThread(
            []() { StopWinRecordingSession(false, nullptr, true); });
        return 0;
      }
      if (::PtInRect(&g_recorder.restart_btn, pt)) {
        InvokeDartMethod("onRecordingRestartRequested", EncodableValue());
        return 0;
      }
      if (g_recorder.record_audio && ::PtInRect(&g_recorder.mute_btn, pt)) {
        bool now_muted = !g_recorder.mic_muted.load();
        g_recorder.mic_muted.store(now_muted);
        ::InvalidateRect(hwnd, nullptr, FALSE);
        EncodableMap args;
        args[EncodableValue("isMuted")] = EncodableValue(now_muted);
        InvokeDartMethod("onRecordingMicMutedChanged", EncodableValue(args));
        return 0;
      }
      if (::PtInRect(&g_recorder.cancel_btn, pt)) {
        PostToPlatformThread(
            []() { StopWinRecordingSession(true, nullptr, true); });
        return 0;
      }
      g_recorder.hud_dragging = true;
      g_recorder.hud_drag_offset = pt;
      ::SetCapture(hwnd);
      return 0;
    }

    case WM_MOUSEMOVE: {
      if (g_recorder.hud_dragging) {
        POINT cursor = {};
        ::GetCursorPos(&cursor);
        ::SetWindowPos(hwnd, HWND_TOPMOST,
                       cursor.x - g_recorder.hud_drag_offset.x,
                       cursor.y - g_recorder.hud_drag_offset.y, 0, 0,
                       SWP_NOSIZE | SWP_NOACTIVATE);
      }
      return 0;
    }

    case WM_LBUTTONUP: {
      if (g_recorder.hud_dragging) {
        g_recorder.hud_dragging = false;
        ::ReleaseCapture();
      }
      return 0;
    }

    case WM_PAINT: {
      PAINTSTRUCT ps;
      HDC hdc = ::BeginPaint(hwnd, &ps);
      RECT client = {};
      ::GetClientRect(hwnd, &client);
      int cw = client.right - client.left;
      int ch = client.bottom - client.top;
      double s = g_recorder.hud_dpi_scale;

      HDC mem_dc = ::CreateCompatibleDC(hdc);
      HBITMAP bmp = ::CreateCompatibleBitmap(hdc, cw, ch);
      HGDIOBJ old_bmp = ::SelectObject(mem_dc, bmp);

      HBRUSH bg = ::CreateSolidBrush(RGB(26, 22, 20));
      ::FillRect(mem_dc, &client, bg);
      ::DeleteObject(bg);

      HPEN border_pen = ::CreatePen(PS_SOLID, 1, RGB(120, 96, 80));
      HGDIOBJ old_pen = ::SelectObject(mem_dc, border_pen);
      HGDIOBJ old_br = ::SelectObject(mem_dc, ::GetStockObject(NULL_BRUSH));
      ::Rectangle(mem_dc, 0, 0, cw, ch);
      ::SelectObject(mem_dc, old_br);
      ::SelectObject(mem_dc, old_pen);
      ::DeleteObject(border_pen);

      ::SetBkMode(mem_dc, TRANSPARENT);
      int rem = g_recorder.countdown_remaining.load();
      int corner = OverlayScalePx(10, s);
      if (rem > 0) {
        RECT num_rect = {0, OverlayScalePx(8, s), cw, ch - OverlayScalePx(30, s)};
        ::SetTextColor(mem_dc, RGB(255, 255, 255));
        std::wstring num = std::to_wstring(rem);
        HGDIOBJ old_f = g_recorder.hud_big_font
                            ? ::SelectObject(mem_dc, g_recorder.hud_big_font)
                            : nullptr;
        ::DrawTextW(mem_dc, num.c_str(), -1, &num_rect,
                    DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        if (old_f) ::SelectObject(mem_dc, old_f);

        RECT hint_rect = {OverlayScalePx(8, s), ch - OverlayScalePx(30, s),
                          cw - OverlayScalePx(8, s), ch - OverlayScalePx(6, s)};
        HGDIOBJ old_hf = g_recorder.hud_hint_font
                             ? ::SelectObject(mem_dc, g_recorder.hud_hint_font)
                             : nullptr;
        ::SetTextColor(mem_dc, RGB(196, 178, 166));
        ::DrawTextW(mem_dc, L"Click or Esc to cancel", -1, &hint_rect,
                    DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        if (old_hf) ::SelectObject(mem_dc, old_hf);
      } else {
        HGDIOBJ old_f = g_recorder.hud_font
                            ? ::SelectObject(mem_dc, g_recorder.hud_font)
                            : nullptr;
        int64_t secs = g_recorder.elapsed_ms.load() / 1000;
        wchar_t time_buf[32] = {};
        std::swprintf(time_buf, 32, L"%02lld:%02lld",
                      static_cast<long long>(secs / 60),
                      static_cast<long long>(secs % 60));
        int time_w = OverlayScalePx(66, s);
        int margin_x = OverlayScalePx(10, s);
        RECT time_rect = {margin_x, OverlayScalePx(6, s), margin_x + time_w,
                          ch - OverlayScalePx(6, s)};
        ::SetTextColor(mem_dc, g_recorder.paused.load() ? RGB(255, 200, 90)
                                                        : RGB(255, 110, 100));
        ::DrawTextW(mem_dc, time_buf, -1, &time_rect,
                    DT_CENTER | DT_VCENTER | DT_SINGLELINE);

        int bx = margin_x + time_w + OverlayScalePx(4, s);
        int by = OverlayScalePx(8, s);
        int bh = ch - OverlayScalePx(16, s);
        int gap = OverlayScalePx(5, s);
        int w_pause = OverlayScalePx(60, s);
        int w_stop = OverlayScalePx(54, s);
        int w_restart = OverlayScalePx(62, s);
        int w_mute = OverlayScalePx(58, s);
        int w_cancel = OverlayScalePx(32, s);

        g_recorder.pause_btn = {bx, by, bx + w_pause, by + bh};
        bx += w_pause + gap;
        g_recorder.stop_btn = {bx, by, bx + w_stop, by + bh};
        bx += w_stop + gap;
        g_recorder.restart_btn = {bx, by, bx + w_restart, by + bh};
        bx += w_restart + gap;
        if (g_recorder.record_audio) {
          g_recorder.mute_btn = {bx, by, bx + w_mute, by + bh};
          bx += w_mute + gap;
        } else {
          g_recorder.mute_btn = {0, 0, 0, 0};
        }
        g_recorder.cancel_btn = {bx, by, bx + w_cancel, by + bh};

        DrawRoundedPill(
            mem_dc, g_recorder.pause_btn, RGB(48, 40, 35), RGB(110, 92, 80),
            g_recorder.paused.load() ? L"Resume" : L"Pause",
            RGB(255, 255, 255), corner);
        DrawRoundedPill(mem_dc, g_recorder.stop_btn, RGB(205, 42, 42),
                        RGB(240, 90, 90), L"Stop", RGB(255, 255, 255), corner);
        DrawRoundedPill(mem_dc, g_recorder.restart_btn, RGB(48, 40, 35),
                        RGB(110, 92, 80), L"Restart", RGB(255, 255, 255),
                        corner);
        if (g_recorder.record_audio) {
          bool muted = g_recorder.mic_muted.load();
          DrawRoundedPill(mem_dc, g_recorder.mute_btn,
                          muted ? RGB(130, 52, 42) : RGB(46, 105, 62),
                          RGB(110, 92, 80), muted ? L"Muted" : L"Mic",
                          RGB(255, 255, 255), corner);
        }
        DrawRoundedPill(mem_dc, g_recorder.cancel_btn, RGB(40, 32, 28),
                        RGB(110, 92, 80), L"X", RGB(220, 200, 190), corner);
        if (old_f) ::SelectObject(mem_dc, old_f);
      }

      ::BitBlt(hdc, 0, 0, cw, ch, mem_dc, 0, 0, SRCCOPY);
      ::SelectObject(mem_dc, old_bmp);
      ::DeleteObject(bmp);
      ::DeleteDC(mem_dc);
      ::EndPaint(hwnd, &ps);
      return 0;
    }

    case WM_CLOSE:
      ::KillTimer(hwnd, kHudTimerId);
      ::DestroyWindow(hwnd);
      return 0;

    case WM_DESTROY: {
      if (g_recorder.countdown_hook) {
        g_recorder_countdown_hook_active.store(false,
                                               std::memory_order_release);
        ::UnhookWindowsHookEx(g_recorder.countdown_hook);
        g_recorder.countdown_hook = nullptr;
      }
      // Gene - Nov, 24, 2026: Ensure capture guide border window on hud_thread is synchronously destroyed before exiting message loop.
      HWND guide = nullptr;
      {
        std::lock_guard<std::mutex> lock(g_recorder.hud_mutex);
        guide = g_recorder.guide_hwnd;
        g_recorder.guide_hwnd = nullptr;
        g_recorder.hud_hwnd = nullptr;
      }
      if (guide && ::IsWindow(guide)) {
        ::DestroyWindow(guide);
      }
      if (g_recorder.hud_font) {
        ::DeleteObject(g_recorder.hud_font);
        g_recorder.hud_font = nullptr;
      }
      if (g_recorder.hud_big_font) {
        ::DeleteObject(g_recorder.hud_big_font);
        g_recorder.hud_big_font = nullptr;
      }
      if (g_recorder.hud_hint_font) {
        ::DeleteObject(g_recorder.hud_hint_font);
        g_recorder.hud_hint_font = nullptr;
      }
      ::PostQuitMessage(0);
      return 0;
    }
  }
  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

void LaunchRecordingHudWindow(int countdown_seconds) {
  CloseRecordingHudWindow();
  // Gene - Dec, 02, 2026: Reset hud_close_requested before spawning hud_thread.
  {
    std::lock_guard<std::mutex> lock(g_recorder.hud_mutex);
    g_recorder.hud_close_requested = false;
  }
  g_recorder.hud_in_countdown_mode = countdown_seconds > 0;
  g_recorder.hud_thread = std::thread([countdown_seconds]() {
    static const wchar_t* kHudClass = L"SnipSnapRecordingHudClass";
    static const wchar_t* kGuideClass = L"SnipSnapRecordingGuideClass";
    static std::atomic<bool> registered{false};
    if (!registered.exchange(true)) {
      WNDCLASSEXW wc = {};
      wc.cbSize = sizeof(WNDCLASSEXW);
      wc.lpfnWndProc = RecordingHudWndProc;
      wc.hInstance = ::GetModuleHandleW(nullptr);
      wc.hCursor = ::LoadCursor(nullptr, IDC_ARROW);
      wc.lpszClassName = kHudClass;
      ::RegisterClassExW(&wc);

      WNDCLASSEXW gc = {};
      gc.cbSize = sizeof(WNDCLASSEXW);
      gc.lpfnWndProc = RecordingGuideWndProc;
      gc.hInstance = ::GetModuleHandleW(nullptr);
      gc.lpszClassName = kGuideClass;
      ::RegisterClassExW(&gc);
    }

    POINT pt = {g_recorder.hud_mon_x + 1, g_recorder.hud_mon_y + 1};
    HMONITOR hmon = ::MonitorFromPoint(pt, MONITOR_DEFAULTTONEAREST);
    double s = std::clamp(static_cast<double>(GetMonitorDpi(hmon)) / 96.0,
                          1.0, 3.0);
    g_recorder.hud_dpi_scale = s;

    g_recorder.hud_font = ::CreateFontW(
        -OverlayScalePx(13, s), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    g_recorder.hud_big_font = ::CreateFontW(
        -OverlayScalePx(68, s), 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_OUTLINE_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, VARIABLE_PITCH, L"Segoe UI");
    g_recorder.hud_hint_font = ::CreateFontW(
        -OverlayScalePx(12, s), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");

    int pad = (std::max)(3, OverlayScalePx(3, s));
    HWND guide_hwnd = ::CreateWindowExW(
        WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW |
            WS_EX_NOACTIVATE,
        kGuideClass, L"SnipSnap Recording Guide", WS_POPUP | WS_VISIBLE,
        g_recorder.rec_x - pad, g_recorder.rec_y - pad,
        g_recorder.rec_w + pad * 2, g_recorder.rec_h + pad * 2, nullptr,
        nullptr, ::GetModuleHandleW(nullptr), nullptr);
    if (guide_hwnd) {
      ::SetLayeredWindowAttributes(guide_hwnd, RGB(0, 0, 0), 0, LWA_COLORKEY);
      ::SetWindowDisplayAffinity(guide_hwnd, WDA_EXCLUDEFROMCAPTURE);
      std::lock_guard<std::mutex> lock(g_recorder.hud_mutex);
      g_recorder.guide_hwnd = guide_hwnd;
    }

    int mx = g_recorder.hud_mon_x;
    int my = g_recorder.hud_mon_y;
    int mw = (std::max)(320, g_recorder.hud_mon_w);
    int mh = (std::max)(240, g_recorder.hud_mon_h);
    int base_pw = g_recorder.record_audio ? 386 : 324;
    int win_w = countdown_seconds > 0 ? OverlayScalePx(168, s)
                                      : OverlayScalePx(base_pw, s);
    int win_h = countdown_seconds > 0 ? OverlayScalePx(172, s)
                                      : OverlayScalePx(48, s);
    int win_x = mx + (mw - win_w) / 2;
    int win_y = countdown_seconds > 0 ? (my + (mh - win_h) / 2)
                                      : (my + OverlayScalePx(24, s));

    HWND hwnd = ::CreateWindowExW(
        WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, kHudClass,
        L"SnipSnap Recording HUD", WS_POPUP | WS_VISIBLE, win_x, win_y, win_w,
        win_h, nullptr, nullptr, ::GetModuleHandleW(nullptr), nullptr);
    bool abort_hud = false;
    {
      std::lock_guard<std::mutex> lock(g_recorder.hud_mutex);
      if (g_recorder.hud_close_requested || !hwnd) {
        abort_hud = true;
        g_recorder.hud_hwnd = nullptr;
        g_recorder.guide_hwnd = nullptr;
      } else {
        g_recorder.hud_hwnd = hwnd;
      }
    }
    if (abort_hud) {
      if (hwnd && ::IsWindow(hwnd)) ::DestroyWindow(hwnd);
      if (guide_hwnd && ::IsWindow(guide_hwnd)) ::DestroyWindow(guide_hwnd);
      if (g_recorder.hud_font) {
        ::DeleteObject(g_recorder.hud_font);
        g_recorder.hud_font = nullptr;
      }
      if (g_recorder.hud_big_font) {
        ::DeleteObject(g_recorder.hud_big_font);
        g_recorder.hud_big_font = nullptr;
      }
      if (g_recorder.hud_hint_font) {
        ::DeleteObject(g_recorder.hud_hint_font);
        g_recorder.hud_hint_font = nullptr;
      }
      return;
    }
    ::SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE);
    if (countdown_seconds > 0) {
      g_recorder_countdown_hook_active.store(true, std::memory_order_release);
      g_recorder.countdown_hook = ::SetWindowsHookExW(
          WH_KEYBOARD_LL, CountdownLowLevelKeyboardProc,
          ::GetModuleHandleW(nullptr), 0);
    }
    MSG msg = {};
    while (::GetMessageW(&msg, nullptr, 0, 0) > 0) {
      ::TranslateMessage(&msg);
      ::DispatchMessageW(&msg);
    }
  });
}

}  // namespace

void StopWinRecordingSession(bool cancel,
                             std::unique_ptr<CaptureMethodResult> result,
                             bool restore_window) {
  RecordCrashBreadcrumb(cancel ? "StopWinRecordingSession:cancel"
                               : "StopWinRecordingSession:stop");
  PlatformSafeResult shared_result(std::move(result));
  if (!g_recorder.active.load() && !g_recorder.stopping.load()) {
    if (g_recorder.webcam_recorder) {
      g_recorder.webcam_recorder->Stop(true);
      g_recorder.webcam_recorder.reset();
    }
    CloseRecordingHudWindow();
    if (restore_window) SetMainWindowVisible(true);
    if (shared_result) shared_result->Success(EncodableValue());
    return;
  }
  if (g_recorder.stopping.exchange(true)) {
    if (cancel) g_recorder.cancelled.store(true);
    if (shared_result) shared_result->Success(EncodableValue());
    return;
  }

  if (cancel) g_recorder.cancelled.store(true);
  g_recorder.active.store(false);
  g_recorder.countdown_remaining.store(0);
  // Gene - Dec, 26, 2026: stop companion webcam recorder alongside screen worker and attach webcamPath when written
  std::shared_ptr<WinWebcamRecorder> cam_to_stop(
      std::move(g_recorder.webcam_recorder));

  std::thread([cancel, restore_window, shared_result, cam_to_stop]() {
    std::wstring written_cam_path;
    {
      std::lock_guard<std::mutex> lock(g_recorder.join_mutex);
      if (g_recorder.worker.joinable()) {
        g_recorder.worker.join();
      }
      if (cam_to_stop) {
        written_cam_path = cam_to_stop->Stop(cancel);
      }
      CloseRecordingHudWindow();
    }
    PostToPlatformThread(
        [cancel, restore_window, shared_result, written_cam_path]() {
          g_recorder.stopping.store(false);
          if (restore_window) SetMainWindowVisible(true);

          bool valid = !cancel && !g_recorder.cancelled.load() &&
                       g_recorder.wrote_valid_video.load();
          if (!valid) {
            ::DeleteFileW(g_recorder.target_path.c_str());
            ::DeleteFileW(g_recorder.thumbnail_path.c_str());
            if (!written_cam_path.empty()) {
              ::DeleteFileW(written_cam_path.c_str());
            }
            if (shared_result) {
              shared_result->Success(EncodableValue());
            } else if (!cancel && !g_recorder.cancelled.load() &&
                       g_recorder.init_failed.load()) {
              EncodableMap err_map;
              err_map[EncodableValue("error")] = EncodableValue(
                  "Could not initialize Windows video encoder for this capture "
                  "region or output path.");
              InvokeDartMethod("onRecordingStopped", EncodableValue(err_map));
            } else {
              InvokeDartMethod("onRecordingCancelled", EncodableValue());
            }
            return;
          }

          std::vector<StudioClickEvent> clicks_snapshot;
          std::vector<StudioKeystrokeEvent> keystrokes_snapshot;
          {
            std::lock_guard<std::mutex> ev_lock(g_recorder.events_mutex);
            clicks_snapshot = g_recorder.recorded_clicks;
            keystrokes_snapshot = g_recorder.recorded_keystrokes;
          }

          EncodableList click_list;
          click_list.reserve(clicks_snapshot.size());
          for (const auto& c : clicks_snapshot) {
            EncodableMap cm;
            cm[EncodableValue("timestampMs")] = EncodableValue(c.timestamp_ms);
            cm[EncodableValue("x")] = EncodableValue(c.x);
            cm[EncodableValue("y")] = EncodableValue(c.y);
            cm[EncodableValue("button")] = EncodableValue(c.button);
            click_list.push_back(EncodableValue(cm));
          }

          EncodableList keystroke_list;
          keystroke_list.reserve(keystrokes_snapshot.size());
          for (const auto& ks : keystrokes_snapshot) {
            EncodableMap km;
            km[EncodableValue("timestampMs")] = EncodableValue(ks.timestamp_ms);
            EncodableList kl;
            for (const auto& k : ks.keys) {
              kl.push_back(EncodableValue(k));
            }
            km[EncodableValue("keys")] = EncodableValue(kl);
            km[EncodableValue("displayLabel")] =
                EncodableValue(ks.display_label);
            keystroke_list.push_back(EncodableValue(km));
          }

          EncodableMap map;
          map[EncodableValue("filePath")] =
              EncodableValue(WideToUtf8(g_recorder.target_path));
          map[EncodableValue("thumbnailPath")] =
              EncodableValue(WideToUtf8(g_recorder.thumbnail_path));
          map[EncodableValue("width")] = EncodableValue(g_recorder.rec_w);
          map[EncodableValue("height")] = EncodableValue(g_recorder.rec_h);
          map[EncodableValue("durationMs")] = EncodableValue(
              static_cast<int64_t>(g_recorder.elapsed_ms.load()));
          map[EncodableValue("hasAudio")] =
              EncodableValue(g_recorder.actual_has_audio.load());
          map[EncodableValue("clickEvents")] = EncodableValue(click_list);
          map[EncodableValue("keystrokeEvents")] =
              EncodableValue(keystroke_list);
          if (!written_cam_path.empty()) {
            map[EncodableValue("webcamPath")] =
                EncodableValue(WideToUtf8(written_cam_path));
          }
          if (shared_result) {
            shared_result->Success(EncodableValue(map));
          } else {
            InvokeDartMethod("onRecordingStopped", EncodableValue(map));
          }
        });
  }).detach();
}

bool StartWinRecordingSession(
    const std::wstring& target_path, const std::wstring& thumbnail_path, int x,
    int y, int width, int height, int fps, bool record_audio,
    const std::string& mic_device_id, bool record_system_audio,
    bool record_cursor, bool highlight_clicks, int countdown_seconds,
    bool record_keystrokes, bool record_webcam,
    const std::string& webcam_device_id,
    const std::wstring& webcam_target_path, bool webcam_mirrored) {
  if (g_recorder.active.load() || g_recorder.stopping.load()) return false;

  int even_w = (width % 2 == 0) ? width : (width - 1);
  int even_h = (height % 2 == 0) ? height : (height - 1);
  if (even_w < 16 || even_h < 16) return false;

  int clamped_countdown = std::clamp(countdown_seconds, 0, 10);
  POINT rec_center = {x + even_w / 2, y + even_h / 2};
  RECT mon = GetMonitorRectForScreenPoint(rec_center);

  g_recorder.target_path = target_path;
  g_recorder.thumbnail_path = thumbnail_path;
  g_recorder.mic_device_id = mic_device_id;
  g_recorder.rec_x = x;
  g_recorder.rec_y = y;
  g_recorder.rec_w = even_w;
  g_recorder.rec_h = even_h;
  g_recorder.hud_mon_x = static_cast<int>(mon.left);
  g_recorder.hud_mon_y = static_cast<int>(mon.top);
  g_recorder.hud_mon_w =
      (std::max)(320, static_cast<int>(mon.right - mon.left));
  g_recorder.hud_mon_h =
      (std::max)(240, static_cast<int>(mon.bottom - mon.top));
  g_recorder.fps = std::clamp(fps, 15, 60);
  g_recorder.record_audio = record_audio;
  g_recorder.record_system_audio = record_system_audio;
  g_recorder.record_cursor = record_cursor;
  g_recorder.highlight_clicks = highlight_clicks;
  g_recorder.record_keystrokes = record_keystrokes;
  {
    std::lock_guard<std::mutex> ev_lock(g_recorder.events_mutex);
    g_recorder.recorded_clicks.clear();
    g_recorder.recorded_keystrokes.clear();
  }
  g_recorder.paused.store(false);
  g_recorder.cancelled.store(false);
  g_recorder.wrote_valid_video.store(false);
  // Gene - Dec, 02, 2026: Reset encoder init_failed flag on new recording session.
  g_recorder.init_failed.store(false);
  g_recorder.mic_muted.store(false);
  g_recorder.countdown_remaining.store(clamped_countdown);
  g_recorder.elapsed_ms.store(0);
  g_recorder.actual_has_audio.store(false);
  g_recorder.active.store(true);

  LaunchRecordingHudWindow(clamped_countdown);

  // Gene - Dec, 26, 2026: start companion webcam recorder when requested (non-fatal if camera fails)
  if (g_recorder.webcam_recorder) {
    g_recorder.webcam_recorder->Stop(true);
    g_recorder.webcam_recorder.reset();
  }
  if (record_webcam && !webcam_target_path.empty()) {
    auto cam = std::make_unique<WinWebcamRecorder>();
    auto elapsed_provider = []() -> int64_t {
      if (!g_recorder.active.load() || g_recorder.cancelled.load() ||
          g_recorder.paused.load() ||
          g_recorder.countdown_remaining.load() > 0) {
        return -1;
      }
      return g_recorder.elapsed_ms.load();
    };
    if (cam->Start(webcam_target_path, webcam_device_id, webcam_mirrored, mon,
                   std::move(elapsed_provider))) {
      g_recorder.webcam_recorder = std::move(cam);
    }
  }

  g_recorder.worker = std::thread([clamped_countdown]() {
    ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ::MFStartup(MF_VERSION);

    if (clamped_countdown > 0) {
      auto cd_start = std::chrono::steady_clock::now();
      while (g_recorder.active.load() && !g_recorder.cancelled.load()) {
        auto elapsed_cd_ms =
            std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now() - cd_start)
                .count();
        int total_cd_ms = clamped_countdown * 1000;
        if (elapsed_cd_ms >= total_cd_ms) {
          g_recorder.countdown_remaining.store(0);
          RefreshRecordingHudWindow();
          break;
        }
        int rem_sec =
            static_cast<int>((total_cd_ms - elapsed_cd_ms + 999) / 1000);
        g_recorder.countdown_remaining.store(rem_sec);
        std::this_thread::sleep_for(std::chrono::milliseconds(60));
      }
      if (!g_recorder.active.load() || g_recorder.cancelled.load()) {
        ::MFShutdown();
        ::CoUninitialize();
        return;
      }
    }

    int w = g_recorder.rec_w;
    int h = g_recorder.rec_h;
    int rec_fps = g_recorder.fps;

    ComPtr<IMFSinkWriter> writer;
    DWORD video_stream_index = 0;
    DWORD audio_stream_index = 1;
    bool has_audio_stream = false;
    auto hw_attrs = CreateHardwareMfAttributes(false);
    HRESULT hr = ::MFCreateSinkWriterFromURL(
        g_recorder.target_path.c_str(), nullptr, hw_attrs.Get(), &writer);
    if (FAILED(hr) || !writer) {
      hr = ::MFCreateSinkWriterFromURL(g_recorder.target_path.c_str(), nullptr,
                                       nullptr, &writer);
    }

    if (SUCCEEDED(hr)) {
      ComPtr<IMFMediaType> out_type;
      ::MFCreateMediaType(&out_type);
      out_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      out_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
      out_type->SetUINT32(
          MF_MT_AVG_BITRATE,
          static_cast<UINT32>(std::clamp(w * h * 4, 2000000, 20000000)));
      out_type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
      ::MFSetAttributeSize(out_type.Get(), MF_MT_FRAME_SIZE,
                           static_cast<UINT32>(w), static_cast<UINT32>(h));
      ::MFSetAttributeRatio(out_type.Get(), MF_MT_FRAME_RATE,
                            static_cast<UINT32>(rec_fps), 1);
      ::MFSetAttributeRatio(out_type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
      hr = writer->AddStream(out_type.Get(), &video_stream_index);
    }

    if (SUCCEEDED(hr)) {
      ComPtr<IMFMediaType> in_type;
      ::MFCreateMediaType(&in_type);
      in_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      in_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
      in_type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
      ::MFSetAttributeSize(in_type.Get(), MF_MT_FRAME_SIZE,
                           static_cast<UINT32>(w), static_cast<UINT32>(h));
      ::MFSetAttributeRatio(in_type.Get(), MF_MT_FRAME_RATE,
                            static_cast<UINT32>(rec_fps), 1);
      ::MFSetAttributeRatio(in_type.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
      hr = writer->SetInputMediaType(video_stream_index, in_type.Get(), nullptr);
    }

    WasapiCaptureStream sys_loopback;
    WasapiCaptureStream mic_capture;
    bool sys_open = false;
    bool mic_open = false;
    if (SUCCEEDED(hr) &&
        (g_recorder.record_system_audio || g_recorder.record_audio)) {
      if (g_recorder.record_system_audio) {
        sys_open = sys_loopback.Open(true, L"");
      }
      if (g_recorder.record_audio) {
        mic_open =
            mic_capture.Open(false, Utf8ToWide(g_recorder.mic_device_id));
      }
      if (sys_open || mic_open) {
        ComPtr<IMFMediaType> a_out;
        ComPtr<IMFMediaType> a_in;
        ::MFCreateMediaType(&a_out);
        a_out->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        a_out->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_AAC);
        a_out->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        a_out->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, 48000);
        a_out->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 2);
        a_out->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 20000);

        ::MFCreateMediaType(&a_in);
        a_in->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        a_in->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
        a_in->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        a_in->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, 48000);
        a_in->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 2);
        a_in->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 4);
        a_in->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 192000);

        if (SUCCEEDED(writer->AddStream(a_out.Get(), &audio_stream_index)) &&
            SUCCEEDED(writer->SetInputMediaType(audio_stream_index, a_in.Get(),
                                                nullptr))) {
          has_audio_stream = true;
          g_recorder.actual_has_audio.store(true);
        }
      }
    }

    if (SUCCEEDED(hr)) {
      hr = writer->BeginWriting();
    }

    bool saved_thumb = false;
    int64_t frame_duration_100ns = 10000000LL / rec_fps;
    int64_t active_100ns = 0;
    int64_t last_video_ts = -frame_duration_100ns;
    int64_t frames_written = 0;
    int64_t audio_frames_written = 0;
    auto frame_interval = std::chrono::microseconds(1000000 / rec_fps);
    auto last_wall = std::chrono::steady_clock::now();
    std::vector<uint8_t> frame_bgra;
    PersistentGdiRectGrabber rec_gdi;
    std::vector<ClickPulse> click_pulses;
    // Gene - Dec, 26, 2026: seed mouse and key edge trackers for click and opt-in keystroke capture
    constexpr size_t kMaxRecordedEvents = 5000;
    bool prev_lbutton = (::GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0;
    bool prev_rbutton = (::GetAsyncKeyState(VK_RBUTTON) & 0x8000) != 0;
    std::array<bool, 256> prev_vk_down{};
    if (g_recorder.record_keystrokes) {
      for (UINT vk = 0x08; vk <= 0xFE; ++vk) {
        prev_vk_down[vk] =
            (::GetAsyncKeyState(static_cast<int>(vk)) & 0x8000) != 0;
      }
    }
    std::string last_keystroke_label;
    auto last_keystroke_time = std::chrono::steady_clock::time_point{};
    std::deque<float> sys_queue;
    std::deque<float> mic_queue;

    while (SUCCEEDED(hr) && g_recorder.active.load()) {
      auto loop_start = std::chrono::steady_clock::now();
      int64_t delta_100ns =
          std::chrono::duration_cast<std::chrono::nanoseconds>(loop_start -
                                                               last_wall)
              .count() /
          100LL;
      last_wall = loop_start;
      bool paused_now = g_recorder.paused.load();

      if (sys_open) sys_loopback.Drain48kStereo(&sys_queue, paused_now);
      if (mic_open) mic_capture.Drain48kStereo(&mic_queue, paused_now);
      while (sys_queue.size() > 96000) sys_queue.pop_front();
      while (mic_queue.size() > 96000) mic_queue.pop_front();

      if (paused_now) {
        prev_lbutton = (::GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0;
        prev_rbutton = (::GetAsyncKeyState(VK_RBUTTON) & 0x8000) != 0;
        if (g_recorder.record_keystrokes) {
          for (UINT vk = 0x08; vk <= 0xFE; ++vk) {
            prev_vk_down[vk] =
                (::GetAsyncKeyState(static_cast<int>(vk)) & 0x8000) != 0;
          }
        }
      } else {
        if (frames_written > 0 && delta_100ns > 0) {
          active_100ns += delta_100ns;
        }
        {
          bool ldown = (::GetAsyncKeyState(VK_LBUTTON) & 0x8000) != 0;
          bool rdown = (::GetAsyncKeyState(VK_RBUTTON) & 0x8000) != 0;
          bool lclick = ldown && !prev_lbutton;
          bool rclick = rdown && !prev_rbutton;
          prev_lbutton = ldown;
          prev_rbutton = rdown;
          if (lclick || rclick) {
            POINT cpt = {};
            if (::GetCursorPos(&cpt)) {
              if (g_recorder.highlight_clicks) {
                ClickPulse pulse;
                pulse.screen_x = cpt.x;
                pulse.screen_y = cpt.y;
                pulse.started_at = loop_start;
                pulse.right_button = rclick;
                click_pulses.push_back(pulse);
              }
              HWND under_cursor = ::WindowFromPoint(cpt);
              HWND root_under =
                  under_cursor ? ::GetAncestor(under_cursor, GA_ROOT) : nullptr;
              HWND hud_hwnd_local = nullptr;
              {
                std::lock_guard<std::mutex> hlock(g_recorder.hud_mutex);
                hud_hwnd_local = g_recorder.hud_hwnd;
              }
              bool on_hud = (hud_hwnd_local != nullptr &&
                             root_under == hud_hwnd_local);
              if (!on_hud && cpt.x >= g_recorder.rec_x &&
                  cpt.x < g_recorder.rec_x + w && cpt.y >= g_recorder.rec_y &&
                  cpt.y < g_recorder.rec_y + h) {
                StudioClickEvent click_ev;
                click_ev.timestamp_ms = active_100ns / 10000LL;
                click_ev.x = std::clamp(
                    static_cast<double>(cpt.x - g_recorder.rec_x) /
                        static_cast<double>(w),
                    0.0, 1.0);
                click_ev.y = std::clamp(
                    static_cast<double>(cpt.y - g_recorder.rec_y) /
                        static_cast<double>(h),
                    0.0, 1.0);
                click_ev.button = rclick ? "right" : "left";
                std::lock_guard<std::mutex> ev_lock(g_recorder.events_mutex);
                if (g_recorder.recorded_clicks.size() < kMaxRecordedEvents) {
                  g_recorder.recorded_clicks.push_back(std::move(click_ev));
                }
              }
            }
          }
          if (g_recorder.highlight_clicks) {
            click_pulses.erase(
                std::remove_if(
                    click_pulses.begin(), click_pulses.end(),
                    [&](const ClickPulse& p) {
                      return std::chrono::duration_cast<
                                 std::chrono::milliseconds>(loop_start -
                                                            p.started_at)
                                 .count() > 360;
                    }),
                click_pulses.end());
          }
        }

        if (g_recorder.record_keystrokes) {
          bool ctrl = (::GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
          bool alt = (::GetAsyncKeyState(VK_MENU) & 0x8000) != 0;
          bool shift = (::GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0;
          bool win = ((::GetAsyncKeyState(VK_LWIN) & 0x8000) != 0) ||
                     ((::GetAsyncKeyState(VK_RWIN) & 0x8000) != 0);
          bool has_primary_mod = ctrl || alt || win;
          bool password_focused = IsPasswordFieldFocused();

          for (UINT vk = 0x08; vk <= 0xFE; ++vk) {
            bool is_down =
                (::GetAsyncKeyState(static_cast<int>(vk)) & 0x8000) != 0;
            bool rising = is_down && !prev_vk_down[vk];
            prev_vk_down[vk] = is_down;
            if (!rising || password_focused || ShouldSkipKeyPollVk(vk)) {
              continue;
            }
            std::string key_label =
                FormatRecordedVirtualKey(vk, has_primary_mod);
            if (key_label.empty()) continue;

            std::vector<std::string> keys;
            if (ctrl) keys.push_back("Ctrl");
            if (alt) keys.push_back("Alt");
            if (shift) keys.push_back("Shift");
            if (win) keys.push_back("Win");
            keys.push_back(key_label);

            std::string display_label;
            for (size_t ki = 0; ki < keys.size(); ++ki) {
              if (ki > 0) display_label.push_back('+');
              display_label += keys[ki];
            }

            bool is_dup = false;
            if (display_label == last_keystroke_label &&
                last_keystroke_time != std::chrono::steady_clock::time_point{}) {
              auto since_ms =
                  std::chrono::duration_cast<std::chrono::milliseconds>(
                      loop_start - last_keystroke_time)
                      .count();
              if (since_ms >= 0 && since_ms < 120) {
                is_dup = true;
              }
            }
            if (is_dup) continue;

            last_keystroke_label = display_label;
            last_keystroke_time = loop_start;

            StudioKeystrokeEvent ks_ev;
            ks_ev.timestamp_ms = active_100ns / 10000LL;
            ks_ev.keys = std::move(keys);
            ks_ev.display_label = std::move(display_label);
            std::lock_guard<std::mutex> ev_lock(g_recorder.events_mutex);
            if (g_recorder.recorded_keystrokes.size() < kMaxRecordedEvents) {
              g_recorder.recorded_keystrokes.push_back(std::move(ks_ev));
            }
          }
        }

        if (CaptureScreenRectBgraWithCursor(g_recorder.rec_x, g_recorder.rec_y,
                                            w, h, g_recorder.record_cursor,
                                            &frame_bgra, &rec_gdi)) {
          if (g_recorder.highlight_clicks && !click_pulses.empty()) {
            CompositeClickPulsesOntoBgra(&frame_bgra, g_recorder.rec_x,
                                         g_recorder.rec_y, w, h, click_pulses,
                                         loop_start);
          }

          if (!saved_thumb && !g_recorder.thumbnail_path.empty()) {
            SaveBgraToPngFile(frame_bgra.data(), w, h, w * 4,
                              g_recorder.thumbnail_path);
            saved_thumb = true;
          }

          DWORD cb_width = static_cast<DWORD>(w * 4);
          DWORD cb_buffer = cb_width * static_cast<DWORD>(h);
          ComPtr<IMFMediaBuffer> buffer;
          if (SUCCEEDED(::MFCreateMemoryBuffer(cb_buffer, &buffer))) {
            BYTE* dst = nullptr;
            if (SUCCEEDED(buffer->Lock(&dst, nullptr, nullptr))) {
              bool converted = snipsnap_bgra_to_bottom_up_bgrx(
                  frame_bgra.data(), static_cast<int32_t>(w),
                  static_cast<int32_t>(h), static_cast<int32_t>(cb_width), dst,
                  static_cast<int32_t>(cb_width));
              buffer->Unlock();
              if (converted) {
                buffer->SetCurrentLength(cb_buffer);
                ComPtr<IMFSample> sample;
                if (SUCCEEDED(::MFCreateSample(&sample))) {
                  int64_t pts = (std::max)(int64_t{0}, active_100ns);
                  if (frames_written > 0 && pts <= last_video_ts) {
                    pts = last_video_ts + 10000LL;
                  }
                  last_video_ts = pts;
                  sample->AddBuffer(buffer.Get());
                  sample->SetSampleTime(pts);
                  sample->SetSampleDuration(frame_duration_100ns);
                  writer->WriteSample(video_stream_index, sample.Get());
                  ++frames_written;
                  g_recorder.elapsed_ms.store(
                      (pts + frame_duration_100ns) / 10000LL);
                }
              }
            }
          }

          if (has_audio_stream) {
            int64_t target_audio_frames =
                ((active_100ns + frame_duration_100ns) * 48000LL) / 10000000LL;
            int64_t frames_to_write =
                (std::min)(int64_t{48000},
                           target_audio_frames - audio_frames_written);
            if (frames_to_write > 0) {
              DWORD audio_bytes = static_cast<DWORD>(frames_to_write * 4);
              ComPtr<IMFMediaBuffer> a_buf;
              if (SUCCEEDED(::MFCreateMemoryBuffer(audio_bytes, &a_buf))) {
                BYTE* adst = nullptr;
                if (SUCCEEDED(a_buf->Lock(&adst, nullptr, nullptr))) {
                  int16_t* pcm = reinterpret_cast<int16_t*>(adst);
                  bool muted_now = g_recorder.mic_muted.load();
                  for (int64_t i = 0; i < frames_to_write; ++i) {
                    float sl = 0.0f;
                    float sr = 0.0f;
                    if (sys_queue.size() >= 2) {
                      sl += sys_queue.front();
                      sys_queue.pop_front();
                      sr += sys_queue.front();
                      sys_queue.pop_front();
                    }
                    if (mic_queue.size() >= 2) {
                      float ml = mic_queue.front();
                      mic_queue.pop_front();
                      float mr = mic_queue.front();
                      mic_queue.pop_front();
                      if (!muted_now) {
                        sl += ml;
                        sr += mr;
                      }
                    }
                    sl = std::clamp(sl, -1.0f, 1.0f);
                    sr = std::clamp(sr, -1.0f, 1.0f);
                    pcm[i * 2 + 0] = static_cast<int16_t>(sl * 32767.0f);
                    pcm[i * 2 + 1] = static_cast<int16_t>(sr * 32767.0f);
                  }
                  a_buf->Unlock();
                  a_buf->SetCurrentLength(audio_bytes);

                  ComPtr<IMFSample> a_sample;
                  if (SUCCEEDED(::MFCreateSample(&a_sample))) {
                    int64_t a_time =
                        (audio_frames_written * 10000000LL) / 48000LL;
                    int64_t a_dur = (frames_to_write * 10000000LL) / 48000LL;
                    a_sample->AddBuffer(a_buf.Get());
                    a_sample->SetSampleTime(a_time);
                    a_sample->SetSampleDuration(a_dur);
                    writer->WriteSample(audio_stream_index, a_sample.Get());
                    audio_frames_written += frames_to_write;
                  }
                }
              }
            }
          }
        }
      }
      auto elapsed = std::chrono::steady_clock::now() - loop_start;
      if (elapsed < frame_interval) {
        std::this_thread::sleep_for(frame_interval - elapsed);
      }
    }

    sys_loopback.Close();
    mic_capture.Close();

    if (writer && !g_recorder.cancelled.load() && frames_written > 0) {
      if (SUCCEEDED(writer->Finalize())) {
        g_recorder.wrote_valid_video.store(true);
      }
    }
    // Gene - Dec, 2, 2026: release hardware attributes before MFShutdown and CoUninitialize
    writer.Reset();
    hw_attrs.Reset();
    ::MFShutdown();
    ::CoUninitialize();

    // Gene - Dec, 02, 2026: If Media Foundation initialization failed before entering the capture loop, trigger platform-thread teardown so HUD/border close and main window restores instead of freezing at 00:00.
    if (FAILED(hr) && g_recorder.active.load() && !g_recorder.stopping.load() &&
        !g_recorder.cancelled.load()) {
      g_recorder.init_failed.store(true);
      PostToPlatformThread(
          []() { StopWinRecordingSession(false, nullptr, true); });
    }
  });

  return true;
}

bool IsWinRecordingActive() { return g_recorder.active.load(); }

void SetWinRecordingPaused(bool paused) {
  g_recorder.paused.store(paused);
  RefreshRecordingHudWindow();
}

void SetWinRecordingMicMuted(bool muted) {
  g_recorder.mic_muted.store(muted);
  RefreshRecordingHudWindow();
}

void ShutdownWinRecordingSession() {
  if (g_recorder.active.load() || g_recorder.stopping.load()) {
    g_recorder.cancelled.store(true);
    g_recorder.active.store(false);
    g_recorder.countdown_remaining.store(0);
  }
  {
    std::lock_guard<std::mutex> lock(g_recorder.join_mutex);
    if (g_recorder.worker.joinable()) {
      g_recorder.worker.join();
    }
    if (g_recorder.webcam_recorder) {
      g_recorder.webcam_recorder->Stop(true);
      g_recorder.webcam_recorder.reset();
    }
    CloseRecordingHudWindow();
  }
}

}  // namespace snipsnap_win
