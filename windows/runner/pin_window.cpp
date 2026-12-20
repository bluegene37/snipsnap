// Gene - Dec, 20, 2026: native Win32 layered floating pin windows for pinned captures
#include <windows.h>
#include <windowsx.h>
#include <dwmapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <climits>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>

#include "pin_window.h"

namespace {

using Microsoft::WRL::ComPtr;

constexpr wchar_t kPinWindowClassName[] = L"SnipSnapPinWindow";
constexpr int kCloseChipSize = 22;
constexpr int kCloseChipInset = 6;
constexpr int kResizeGripThickness = 8;
constexpr int kMinPinSide = 120;
constexpr int kMinResizeWidth = 100;
constexpr int kMinResizeHeight = 48;
constexpr BYTE kMinOpacity = 64;
constexpr DWORD kDwmAttrWindowCornerPreference = 33;
constexpr DWORD kDwmCornerRoundSmall = 3;

enum PinMenuId : UINT_PTR {
  kMenuOpacity100 = 1001,
  kMenuOpacity80 = 1002,
  kMenuOpacity60 = 1003,
  kMenuOpacity40 = 1004,
  kMenuResetSize = 1005,
  kMenuToggleTopmost = 1006,
  kMenuClosePin = 1007,
  kMenuCloseAllPins = 1008,
};

struct PinWindowState {
  HBITMAP dib = nullptr;
  int image_width = 0;
  int image_height = 0;
  int natural_width = 0;
  int natural_height = 0;
  double aspect_ratio = 1.0;
  BYTE alpha = 255;
  bool always_on_top = true;
  bool hovering = false;
  bool tracking_client_leave = false;
  bool tracking_nc_leave = false;
};

std::vector<HWND> g_pin_windows;
int g_next_pin_id = 1;
bool g_pin_class_registered = false;

std::wstring Utf8ToWidePin(const std::string& input) {
  if (input.empty()) return L"";
  const int needed = MultiByteToWideChar(
      CP_UTF8, 0, input.data(), static_cast<int>(input.size()), nullptr, 0);
  if (needed <= 0) return L"";
  std::wstring out(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, input.data(), static_cast<int>(input.size()),
                      &out[0], needed);
  return out;
}

RECT GetCloseChipRect(const RECT& client_rect) {
  RECT r;
  r.right = client_rect.right - kCloseChipInset;
  r.left = r.right - kCloseChipSize;
  r.top = client_rect.top + kCloseChipInset;
  r.bottom = r.top + kCloseChipSize;
  return r;
}

bool DecodePngToTopDownDib(const std::vector<uint8_t>& png_bytes,
                           HBITMAP* out_dib,
                           int* out_width,
                           int* out_height) {
  if (png_bytes.empty() || png_bytes.size() > static_cast<size_t>(MAXDWORD)) {
    return false;
  }
  const HRESULT com_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool should_uninit = SUCCEEDED(com_hr);

  bool ok = false;
  {
    ComPtr<IWICImagingFactory> factory;
    HRESULT hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&factory));
    if (SUCCEEDED(hr) && factory) {
      ComPtr<IWICStream> stream;
      hr = factory->CreateStream(&stream);
      if (SUCCEEDED(hr) && stream) {
        hr = stream->InitializeFromMemory(
            const_cast<BYTE*>(reinterpret_cast<const BYTE*>(png_bytes.data())),
            static_cast<DWORD>(png_bytes.size()));
      }
      ComPtr<IWICBitmapDecoder> decoder;
      if (SUCCEEDED(hr)) {
        hr = factory->CreateDecoderFromStream(
            stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder);
      }
      ComPtr<IWICBitmapFrameDecode> frame;
      if (SUCCEEDED(hr) && decoder) {
        hr = decoder->GetFrame(0, &frame);
      }
      UINT w = 0;
      UINT h = 0;
      if (SUCCEEDED(hr) && frame) {
        hr = frame->GetSize(&w, &h);
      }
      if (SUCCEEDED(hr) && w > 0 && h > 0 &&
          w <= static_cast<UINT>(INT_MAX / 4) &&
          h <= static_cast<UINT>(INT_MAX)) {
        ComPtr<IWICFormatConverter> converter;
        hr = factory->CreateFormatConverter(&converter);
        if (SUCCEEDED(hr) && converter) {
          hr = converter->Initialize(frame.Get(), GUID_WICPixelFormat32bppBGRA,
                                     WICBitmapDitherTypeNone, nullptr, 0.0,
                                     WICBitmapPaletteTypeCustom);
        }
        if (SUCCEEDED(hr)) {
          const uint64_t stride64 = static_cast<uint64_t>(w) * 4ULL;
          const uint64_t size64 = stride64 * static_cast<uint64_t>(h);
          if (stride64 <= static_cast<uint64_t>(UINT_MAX) &&
              size64 <= static_cast<uint64_t>(UINT_MAX)) {
            BITMAPINFO bmi = {};
            bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
            bmi.bmiHeader.biWidth = static_cast<LONG>(w);
            bmi.bmiHeader.biHeight = -static_cast<LONG>(h);
            bmi.bmiHeader.biPlanes = 1;
            bmi.bmiHeader.biBitCount = 32;
            bmi.bmiHeader.biCompression = BI_RGB;

            void* bits = nullptr;
            HDC screen_dc = GetDC(nullptr);
            HBITMAP dib = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS,
                                           &bits, nullptr, 0);
            if (screen_dc) ReleaseDC(nullptr, screen_dc);
            if (dib && bits) {
              hr = converter->CopyPixels(nullptr, static_cast<UINT>(stride64),
                                         static_cast<UINT>(size64),
                                         static_cast<BYTE*>(bits));
              if (SUCCEEDED(hr)) {
                *out_dib = dib;
                *out_width = static_cast<int>(w);
                *out_height = static_cast<int>(h);
                ok = true;
              } else {
                DeleteObject(dib);
              }
            }
          }
        }
      }
    }
  }

  if (should_uninit) {
    CoUninitialize();
  }
  return ok;
}

RECT GetWorkAreaForPoint(POINT pt) {
  HMONITOR monitor = MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO mi = {};
  mi.cbSize = sizeof(MONITORINFO);
  if (monitor && GetMonitorInfoW(monitor, &mi)) {
    return mi.rcWork;
  }
  RECT fallback = {0, 0, 1280, 720};
  SystemParametersInfoW(SPI_GETWORKAREA, 0, &fallback, 0);
  return fallback;
}

void ApplyPinOpacity(HWND hwnd, PinWindowState* state, BYTE next_alpha) {
  const int clamped = (std::max)(static_cast<int>(kMinOpacity),
                                 (std::min)(255, static_cast<int>(next_alpha)));
  state->alpha = static_cast<BYTE>(clamped);
  SetLayeredWindowAttributes(hwnd, 0, state->alpha, LWA_ALPHA);
}

void ResizePinCentered(HWND hwnd, PinWindowState* state, int next_w, int next_h) {
  RECT cur = {};
  if (!GetWindowRect(hwnd, &cur)) return;
  const POINT center = {(cur.left + cur.right) / 2, (cur.top + cur.bottom) / 2};
  const RECT work = GetWorkAreaForPoint(center);
  const int max_w = (std::max)(kMinResizeWidth,
                               static_cast<int>((work.right - work.left) * 0.9));
  const int max_h = (std::max)(kMinResizeHeight,
                               static_cast<int>((work.bottom - work.top) * 0.9));

  double w = static_cast<double>(next_w);
  double h = static_cast<double>(next_h);
  if (w < static_cast<double>(kMinResizeWidth)) {
    w = static_cast<double>(kMinResizeWidth);
    h = w / state->aspect_ratio;
  }
  if (h < static_cast<double>(kMinResizeHeight)) {
    h = static_cast<double>(kMinResizeHeight);
    w = h * state->aspect_ratio;
  }
  if (w > static_cast<double>(max_w) || h > static_cast<double>(max_h)) {
    const double scale =
        (std::min)(static_cast<double>(max_w) / w, static_cast<double>(max_h) / h);
    w *= scale;
    h *= scale;
  }

  const int final_w = (std::max)(1, static_cast<int>(std::lround(w)));
  const int final_h = (std::max)(1, static_cast<int>(std::lround(h)));
  int x = center.x - final_w / 2;
  int y = center.y - final_h / 2;
  x = (std::max)(static_cast<int>(work.left),
                 (std::min)(x, static_cast<int>(work.right) - final_w));
  y = (std::max)(static_cast<int>(work.top),
                 (std::min)(y, static_cast<int>(work.bottom) - final_h));
  SetWindowPos(hwnd, nullptr, x, y, final_w, final_h,
               SWP_NOZORDER | SWP_NOACTIVATE);
}

void ResetPinSize(HWND hwnd, PinWindowState* state) {
  RECT cur = {};
  if (!GetWindowRect(hwnd, &cur)) return;
  const RECT work = GetWorkAreaForPoint({cur.left, cur.top});
  const int max_w = (std::max)(kMinResizeWidth,
                               static_cast<int>((work.right - work.left) * 0.9));
  const int max_h = (std::max)(kMinResizeHeight,
                               static_cast<int>((work.bottom - work.top) * 0.9));
  double w = static_cast<double>(state->natural_width);
  double h = static_cast<double>(state->natural_height);
  if (w > static_cast<double>(max_w) || h > static_cast<double>(max_h)) {
    const double scale =
        (std::min)(static_cast<double>(max_w) / w, static_cast<double>(max_h) / h);
    w *= scale;
    h *= scale;
  }
  const int final_w = (std::max)(1, static_cast<int>(std::lround(w)));
  const int final_h = (std::max)(1, static_cast<int>(std::lround(h)));
  int x = static_cast<int>(cur.left);
  int y = static_cast<int>(cur.top);
  x = (std::max)(static_cast<int>(work.left),
                 (std::min)(x, static_cast<int>(work.right) - final_w));
  y = (std::max)(static_cast<int>(work.top),
                 (std::min)(y, static_cast<int>(work.bottom) - final_h));
  SetWindowPos(hwnd, nullptr, x, y, final_w, final_h,
               SWP_NOZORDER | SWP_NOACTIVATE);
}

void ApplyAspectLock(WPARAM edge, RECT* rect, double aspect) {
  if (!rect || aspect <= 0.0) return;
  const bool drag_left =
      edge == WMSZ_LEFT || edge == WMSZ_TOPLEFT || edge == WMSZ_BOTTOMLEFT;
  const bool drag_top =
      edge == WMSZ_TOP || edge == WMSZ_TOPLEFT || edge == WMSZ_TOPRIGHT;
  const bool vertical_only = edge == WMSZ_TOP || edge == WMSZ_BOTTOM;

  double w = static_cast<double>(rect->right - rect->left);
  double h = static_cast<double>(rect->bottom - rect->top);
  if (vertical_only) {
    if (h < static_cast<double>(kMinResizeHeight)) {
      h = static_cast<double>(kMinResizeHeight);
    }
    w = h * aspect;
    if (w < static_cast<double>(kMinResizeWidth)) {
      w = static_cast<double>(kMinResizeWidth);
      h = w / aspect;
    }
  } else {
    if (w < static_cast<double>(kMinResizeWidth)) {
      w = static_cast<double>(kMinResizeWidth);
    }
    h = w / aspect;
    if (h < static_cast<double>(kMinResizeHeight)) {
      h = static_cast<double>(kMinResizeHeight);
      w = h * aspect;
    }
  }

  const LONG target_w = static_cast<LONG>(std::lround(w));
  const LONG target_h = static_cast<LONG>(std::lround(h));
  if (drag_left) {
    rect->left = rect->right - target_w;
  } else {
    rect->right = rect->left + target_w;
  }
  if (drag_top) {
    rect->top = rect->bottom - target_h;
  } else {
    rect->bottom = rect->top + target_h;
  }
}

void ShowPinContextMenu(HWND hwnd, PinWindowState* state, POINT screen_pt) {
  HMENU menu = CreatePopupMenu();
  if (!menu) return;

  auto add_opacity = [&](PinMenuId id, const wchar_t* label, int target) {
    const bool checked = std::abs(static_cast<int>(state->alpha) - target) <= 8;
    AppendMenuW(menu, MF_STRING | (checked ? MF_CHECKED : MF_UNCHECKED), id,
                label);
  };
  add_opacity(kMenuOpacity100, L"Opacity 100%", 255);
  add_opacity(kMenuOpacity80, L"Opacity 80%", 204);
  add_opacity(kMenuOpacity60, L"Opacity 60%", 153);
  add_opacity(kMenuOpacity40, L"Opacity 40%", 102);

  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuResetSize, L"Reset Size");
  AppendMenuW(
      menu, MF_STRING | (state->always_on_top ? MF_CHECKED : MF_UNCHECKED),
      kMenuToggleTopmost, L"Always on Top");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuClosePin, L"Close Pin");
  if (g_pin_windows.size() > 1) {
    AppendMenuW(menu, MF_STRING, kMenuCloseAllPins, L"Close All Pins");
  }

  const UINT cmd = static_cast<UINT>(
      TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, screen_pt.x,
                     screen_pt.y, 0, hwnd, nullptr));
  DestroyMenu(menu);

  switch (cmd) {
    case kMenuOpacity100:
      ApplyPinOpacity(hwnd, state, 255);
      break;
    case kMenuOpacity80:
      ApplyPinOpacity(hwnd, state, 204);
      break;
    case kMenuOpacity60:
      ApplyPinOpacity(hwnd, state, 153);
      break;
    case kMenuOpacity40:
      ApplyPinOpacity(hwnd, state, 102);
      break;
    case kMenuResetSize:
      ResetPinSize(hwnd, state);
      break;
    case kMenuToggleTopmost:
      state->always_on_top = !state->always_on_top;
      SetWindowPos(hwnd, state->always_on_top ? HWND_TOPMOST : HWND_NOTOPMOST,
                   0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
      break;
    case kMenuClosePin:
      DestroyWindow(hwnd);
      break;
    case kMenuCloseAllPins:
      CloseAllFloatingPinWindows();
      break;
    default:
      break;
  }
}

void UpdateHoverState(HWND hwnd, PinWindowState* state, bool is_client_move) {
  if (!state->hovering) {
    state->hovering = true;
    InvalidateRect(hwnd, nullptr, FALSE);
  }
  if (is_client_move && !state->tracking_client_leave) {
    TRACKMOUSEEVENT tme = {};
    tme.cbSize = sizeof(tme);
    tme.dwFlags = TME_LEAVE;
    tme.hwndTrack = hwnd;
    state->tracking_client_leave = TrackMouseEvent(&tme) != FALSE;
  } else if (!is_client_move && !state->tracking_nc_leave) {
    TRACKMOUSEEVENT tme = {};
    tme.cbSize = sizeof(tme);
    tme.dwFlags = TME_LEAVE | TME_NONCLIENT;
    tme.hwndTrack = hwnd;
    state->tracking_nc_leave = TrackMouseEvent(&tme) != FALSE;
  }
}

void HandleMouseLeave(HWND hwnd, PinWindowState* state, bool is_client_leave) {
  if (is_client_leave) {
    state->tracking_client_leave = false;
  } else {
    state->tracking_nc_leave = false;
  }
  POINT pt = {};
  RECT win_rect = {};
  if (GetCursorPos(&pt) && GetWindowRect(hwnd, &win_rect) &&
      PtInRect(&win_rect, pt)) {
    return;
  }
  if (state->hovering) {
    state->hovering = false;
    InvalidateRect(hwnd, nullptr, FALSE);
  }
}

LRESULT CALLBACK PinWindowProc(HWND hwnd,
                               UINT msg,
                               WPARAM wparam,
                               LPARAM lparam) {
  PinWindowState* state =
      reinterpret_cast<PinWindowState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));

  if (msg == WM_NCCREATE) {
    const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return DefWindowProcW(hwnd, msg, wparam, lparam);
  }

  if (!state) {
    return DefWindowProcW(hwnd, msg, wparam, lparam);
  }

  switch (msg) {
    case WM_NCHITTEST: {
      POINT screen_pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      RECT win_rect = {};
      if (!GetWindowRect(hwnd, &win_rect)) return HTCLIENT;

      POINT client_pt = screen_pt;
      ScreenToClient(hwnd, &client_pt);
      RECT client_rect = {};
      GetClientRect(hwnd, &client_rect);
      const RECT close_rect = GetCloseChipRect(client_rect);
      if (PtInRect(&close_rect, client_pt)) {
        return HTCLIENT;
      }

      const bool on_left = screen_pt.x < win_rect.left + kResizeGripThickness;
      const bool on_right = screen_pt.x >= win_rect.right - kResizeGripThickness;
      const bool on_top = screen_pt.y < win_rect.top + kResizeGripThickness;
      const bool on_bottom =
          screen_pt.y >= win_rect.bottom - kResizeGripThickness;

      if (on_top && on_left) return HTTOPLEFT;
      if (on_top && on_right) return HTTOPRIGHT;
      if (on_bottom && on_left) return HTBOTTOMLEFT;
      if (on_bottom && on_right) return HTBOTTOMRIGHT;
      if (on_left) return HTLEFT;
      if (on_right) return HTRIGHT;
      if (on_top) return HTTOP;
      if (on_bottom) return HTBOTTOM;
      return HTCAPTION;
    }

    case WM_SIZING:
      ApplyAspectLock(wparam, reinterpret_cast<RECT*>(lparam),
                      state->aspect_ratio);
      return TRUE;

    case WM_MOUSEMOVE:
      UpdateHoverState(hwnd, state, true);
      return 0;

    case WM_NCMOUSEMOVE:
      UpdateHoverState(hwnd, state, false);
      return DefWindowProcW(hwnd, msg, wparam, lparam);

    case WM_MOUSELEAVE:
      HandleMouseLeave(hwnd, state, true);
      return 0;

    case WM_NCMOUSELEAVE:
      HandleMouseLeave(hwnd, state, false);
      return 0;

    case WM_LBUTTONUP: {
      POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      RECT client_rect = {};
      GetClientRect(hwnd, &client_rect);
      const RECT close_rect = GetCloseChipRect(client_rect);
      if (PtInRect(&close_rect, pt)) {
        DestroyWindow(hwnd);
        return 0;
      }
      return 0;
    }

    case WM_LBUTTONDBLCLK:
    case WM_NCLBUTTONDBLCLK:
      DestroyWindow(hwnd);
      return 0;

    case WM_KEYDOWN:
      if (wparam == VK_ESCAPE) {
        DestroyWindow(hwnd);
        return 0;
      }
      break;

    case WM_MOUSEWHEEL: {
      const short delta = GET_WHEEL_DELTA_WPARAM(wparam);
      const WPARAM keys = GET_KEYSTATE_WPARAM(wparam);
      const int step_dir = delta > 0 ? 1 : (delta < 0 ? -1 : 0);
      if (step_dir == 0) return 0;

      if (keys & MK_SHIFT) {
        const int next_alpha = static_cast<int>(state->alpha) + step_dir * 26;
        ApplyPinOpacity(hwnd, state, static_cast<BYTE>(
            (std::max)(static_cast<int>(kMinOpacity),
                       (std::min)(255, next_alpha))));
        return 0;
      }
      if (keys & MK_CONTROL) {
        RECT win_rect = {};
        if (GetWindowRect(hwnd, &win_rect)) {
          const double factor = step_dir > 0 ? 1.1 : (1.0 / 1.1);
          const int cur_w = static_cast<int>(win_rect.right - win_rect.left);
          const int cur_h = static_cast<int>(win_rect.bottom - win_rect.top);
          ResizePinCentered(
              hwnd, state, static_cast<int>(std::lround(cur_w * factor)),
              static_cast<int>(std::lround(cur_h * factor)));
        }
        return 0;
      }
      return 0;
    }

    case WM_NCRBUTTONUP:
    case WM_RBUTTONUP: {
      POINT pt = {};
      if (!GetCursorPos(&pt)) {
        pt.x = GET_X_LPARAM(lparam);
        pt.y = GET_Y_LPARAM(lparam);
      }
      ShowPinContextMenu(hwnd, state, pt);
      return 0;
    }

    case WM_CONTEXTMENU: {
      if (GET_X_LPARAM(lparam) == -1 && GET_Y_LPARAM(lparam) == -1) {
        RECT win_rect = {};
        GetWindowRect(hwnd, &win_rect);
        POINT pt = {win_rect.left + 16, win_rect.top + 16};
        ShowPinContextMenu(hwnd, state, pt);
      }
      return 0;
    }

    case WM_PAINT: {
      PAINTSTRUCT ps = {};
      HDC hdc = BeginPaint(hwnd, &ps);
      RECT client_rect = {};
      GetClientRect(hwnd, &client_rect);
      const int dst_w = static_cast<int>(client_rect.right - client_rect.left);
      const int dst_h = static_cast<int>(client_rect.bottom - client_rect.top);

      if (state->dib && dst_w > 0 && dst_h > 0) {
        HDC mem_dc = CreateCompatibleDC(hdc);
        if (mem_dc) {
          HGDIOBJ old_bmp = SelectObject(mem_dc, state->dib);
          const int old_mode = SetStretchBltMode(hdc, HALFTONE);
          SetBrushOrgEx(hdc, 0, 0, nullptr);
          StretchBlt(hdc, 0, 0, dst_w, dst_h, mem_dc, 0, 0, state->image_width,
                     state->image_height, SRCCOPY);
          SetStretchBltMode(hdc, old_mode);
          SelectObject(mem_dc, old_bmp);
          DeleteDC(mem_dc);
        }
      }

      HPEN border_pen = CreatePen(PS_SOLID, 1, RGB(96, 96, 102));
      if (border_pen) {
        HGDIOBJ old_pen = SelectObject(hdc, border_pen);
        HGDIOBJ old_brush = SelectObject(hdc, GetStockObject(HOLLOW_BRUSH));
        Rectangle(hdc, 0, 0, dst_w, dst_h);
        SelectObject(hdc, old_brush);
        SelectObject(hdc, old_pen);
        DeleteObject(border_pen);
      }

      if (state->hovering) {
        const RECT close_rect = GetCloseChipRect(client_rect);
        HBRUSH chip_brush = CreateSolidBrush(RGB(28, 28, 32));
        HPEN chip_border = CreatePen(PS_SOLID, 1, RGB(120, 120, 128));
        if (chip_brush && chip_border) {
          HGDIOBJ old_brush = SelectObject(hdc, chip_brush);
          HGDIOBJ old_pen = SelectObject(hdc, chip_border);
          RoundRect(hdc, close_rect.left, close_rect.top, close_rect.right,
                    close_rect.bottom, 6, 6);
          SelectObject(hdc, old_pen);
          SelectObject(hdc, old_brush);
        }
        if (chip_brush) DeleteObject(chip_brush);
        if (chip_border) DeleteObject(chip_border);

        HPEN x_pen = CreatePen(PS_SOLID, 2, RGB(242, 242, 246));
        if (x_pen) {
          HGDIOBJ old_pen = SelectObject(hdc, x_pen);
          const int pad = 7;
          MoveToEx(hdc, close_rect.left + pad, close_rect.top + pad, nullptr);
          LineTo(hdc, close_rect.right - pad, close_rect.bottom - pad);
          MoveToEx(hdc, close_rect.right - pad, close_rect.top + pad, nullptr);
          LineTo(hdc, close_rect.left + pad, close_rect.bottom - pad);
          SelectObject(hdc, old_pen);
          DeleteObject(x_pen);
        }
      }

      EndPaint(hwnd, &ps);
      return 0;
    }

    case WM_NCDESTROY: {
      if (state->dib) {
        DeleteObject(state->dib);
        state->dib = nullptr;
      }
      auto it = std::find(g_pin_windows.begin(), g_pin_windows.end(), hwnd);
      if (it != g_pin_windows.end()) {
        g_pin_windows.erase(it);
      }
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      delete state;
      return DefWindowProcW(hwnd, msg, wparam, lparam);
    }

    default:
      break;
  }

  return DefWindowProcW(hwnd, msg, wparam, lparam);
}

bool EnsurePinWindowClassRegistered() {
  if (g_pin_class_registered) return true;
  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.style = CS_DBLCLKS | CS_HREDRAW | CS_VREDRAW | CS_DROPSHADOW;
  wc.lpfnWndProc = PinWindowProc;
  wc.hInstance = GetModuleHandleW(nullptr);
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  wc.lpszClassName = kPinWindowClassName;
  if (!RegisterClassExW(&wc) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }
  g_pin_class_registered = true;
  return true;
}

}  // namespace

std::string CreateFloatingPinWindow(const std::vector<uint8_t>& png_bytes,
                                    const std::string& title) {
  if (png_bytes.empty()) return "";
  if (!EnsurePinWindowClassRegistered()) return "";

  HBITMAP dib = nullptr;
  int img_w = 0;
  int img_h = 0;
  if (!DecodePngToTopDownDib(png_bytes, &dib, &img_w, &img_h) || !dib ||
      img_w <= 0 || img_h <= 0) {
    return "";
  }

  POINT cursor = {};
  GetCursorPos(&cursor);
  const RECT work = GetWorkAreaForPoint(cursor);
  const double max_w = static_cast<double>(work.right - work.left) * 0.7;
  const double max_h = static_cast<double>(work.bottom - work.top) * 0.7;

  double init_w = static_cast<double>(img_w);
  double init_h = static_cast<double>(img_h);
  const double min_side = (std::min)(init_w, init_h);
  if (min_side > 0.0 && min_side < static_cast<double>(kMinPinSide)) {
    const double up = static_cast<double>(kMinPinSide) / min_side;
    init_w *= up;
    init_h *= up;
  }
  if (init_w > max_w || init_h > max_h) {
    const double down = (std::min)(max_w / init_w, max_h / init_h);
    init_w *= down;
    init_h *= down;
  }

  const int final_w = (std::max)(1, static_cast<int>(std::lround(init_w)));
  const int final_h = (std::max)(1, static_cast<int>(std::lround(init_h)));
  const int offset = static_cast<int>((g_pin_windows.size() % 8) * 24);
  int x = static_cast<int>(work.left + (work.right - work.left - final_w) / 2) +
          offset;
  int y = static_cast<int>(work.top + (work.bottom - work.top - final_h) / 2) +
          offset;
  x = (std::max)(static_cast<int>(work.left),
                 (std::min)(x, static_cast<int>(work.right) - final_w));
  y = (std::max)(static_cast<int>(work.top),
                 (std::min)(y, static_cast<int>(work.bottom) - final_h));

  auto* state = new PinWindowState();
  state->dib = dib;
  state->image_width = img_w;
  state->image_height = img_h;
  state->natural_width = final_w;
  state->natural_height = final_h;
  state->aspect_ratio =
      static_cast<double>(img_w) / static_cast<double>(img_h);

  const std::wstring wide_title =
      title.empty() ? L"Pinned Capture" : Utf8ToWidePin(title);

  HWND hwnd = CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_LAYERED, kPinWindowClassName,
      wide_title.c_str(), WS_POPUP | WS_VISIBLE, x, y, final_w, final_h,
      nullptr, nullptr, GetModuleHandleW(nullptr), state);
  if (!hwnd) {
    DeleteObject(state->dib);
    delete state;
    return "";
  }

  const DWORD corner_pref = kDwmCornerRoundSmall;
  DwmSetWindowAttribute(
      hwnd, static_cast<DWMWINDOWATTRIBUTE>(kDwmAttrWindowCornerPreference),
      &corner_pref, sizeof(corner_pref));
  SetLayeredWindowAttributes(hwnd, 0, state->alpha, LWA_ALPHA);

  g_pin_windows.push_back(hwnd);
  const std::string pin_id = "pin_" + std::to_string(g_next_pin_id++);
  return pin_id;
}

int CloseAllFloatingPinWindows() {
  const std::vector<HWND> snapshot = g_pin_windows;
  int closed = 0;
  for (HWND hwnd : snapshot) {
    if (IsWindow(hwnd)) {
      DestroyWindow(hwnd);
      closed++;
    }
  }
  return closed;
}

int GetFloatingPinCount() {
  return static_cast<int>(g_pin_windows.size());
}
