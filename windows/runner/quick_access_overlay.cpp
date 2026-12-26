// Gene - Dec, 26, 2026: native Win32 quick-access floating capture overlay with WIC thumbnails and OLE drag-out
#include <windows.h>
#include <windowsx.h>
#include <dwmapi.h>
#include <ole2.h>
#include <shlobj.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <atomic>
#include <climits>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "quick_access_overlay.h"

namespace {

using Microsoft::WRL::ComPtr;

constexpr wchar_t kQuickAccessClassName[] = L"SnipSnapQuickAccessOverlayWnd";
constexpr UINT_PTR kTimerIdTick = 1;
constexpr UINT kTimerIntervalMs = 50;
constexpr ULONGLONG kFeedbackDurationMs = 1500ULL;
constexpr LONGLONG kHoverLeaveMinGraceMs = 2000LL;

constexpr int kCardWidthDip = 300;
constexpr int kCardHeightDip = 216;
constexpr int kPreviewWidthDip = 280;
constexpr int kPreviewHeightDip = 140;
constexpr int kCardPaddingDip = 10;
constexpr int kScreenInsetDip = 16;
constexpr int kCardGapDip = 12;
constexpr int kCloseSizeDip = 22;
constexpr int kCloseInsetDip = 6;
constexpr int kDragThresholdDip = 5;

constexpr DWORD kDwmAttrUseImmersiveDarkMode = 20;
constexpr DWORD kDwmAttrUseImmersiveDarkModeLegacy = 19;
constexpr DWORD kDwmAttrWindowCornerPreference = 33;
constexpr DWORD kDwmAttrBorderColor = 34;
constexpr DWORD kDwmCornerRound = 2;

enum class HitRegion {
  kNone = 0,
  kClose,
  kPreview,
  kCopy,
  kEdit,
  kPin,
  kOcr,
  kSave,
};

struct CardPalette {
  COLORREF surface;
  COLORREF border;
  COLORREF preview_bg;
  COLORREF ink;
  COLORREF ink_muted;
  COLORREF hover_fill;
  COLORREF press_fill;
  COLORREF badge_fill;
  COLORREF badge_text;
  COLORREF track_bg;
};

CardPalette GetPalette(bool is_dark) {
  if (is_dark) {
    return CardPalette{
        RGB(0x16, 0x16, 0x16),
        RGB(0x2C, 0x2C, 0x2C),
        RGB(0x0E, 0x0E, 0x0E),
        RGB(0xF2, 0xF2, 0xF2),
        RGB(0xA0, 0xA0, 0xA0),
        RGB(0x24, 0x24, 0x24),
        RGB(0x30, 0x30, 0x30),
        RGB(0xF2, 0xF2, 0xF2),
        RGB(0x14, 0x14, 0x14),
        RGB(0x26, 0x26, 0x26),
    };
  }
  return CardPalette{
      RGB(0xFF, 0xFF, 0xFF),
      RGB(0xE5, 0xE5, 0xE5),
      RGB(0xF7, 0xF7, 0xF7),
      RGB(0x14, 0x14, 0x14),
      RGB(0x66, 0x66, 0x66),
      RGB(0xF2, 0xF2, 0xF2),
      RGB(0xE6, 0xE6, 0xE6),
      RGB(0x14, 0x14, 0x14),
      RGB(0xFF, 0xFF, 0xFF),
      RGB(0xEC, 0xEC, 0xEC),
  };
}

int ScalePx(int dip, double scale) {
  return (std::max)(1, static_cast<int>(std::lround(static_cast<double>(dip) * scale)));
}

UINT QueryMonitorDpi(HMONITOR monitor) {
  using GetDpiForMonitorFn = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
  static GetDpiForMonitorFn get_dpi_for_monitor = []() -> GetDpiForMonitorFn {
    static HMODULE shcore = ::LoadLibraryW(L"shcore.dll");
    if (!shcore) return nullptr;
    return reinterpret_cast<GetDpiForMonitorFn>(
        ::GetProcAddress(shcore, "GetDpiForMonitor"));
  }();

  if (monitor && get_dpi_for_monitor) {
    UINT dpi_x = 96;
    UINT dpi_y = 96;
    if (SUCCEEDED(get_dpi_for_monitor(monitor, 0, &dpi_x, &dpi_y)) &&
        dpi_x >= 72 && dpi_x <= 480) {
      return dpi_x;
    }
  }
  return 96;
}

UINT QueryWindowDpi(HWND hwnd, UINT fallback_dpi) {
  using GetDpiForWindowFn = UINT(WINAPI*)(HWND);
  static GetDpiForWindowFn get_dpi_for_window = []() -> GetDpiForWindowFn {
    HMODULE user32 = ::GetModuleHandleW(L"user32.dll");
    if (!user32) return nullptr;
    return reinterpret_cast<GetDpiForWindowFn>(
        ::GetProcAddress(user32, "GetDpiForWindow"));
  }();

  if (hwnd && get_dpi_for_window) {
    const UINT dpi = get_dpi_for_window(hwnd);
    if (dpi >= 72 && dpi <= 480) {
      return dpi;
    }
  }
  return fallback_dpi >= 72 ? fallback_dpi : 96;
}

double DpiToScale(UINT dpi) {
  return std::clamp(static_cast<double>(dpi) / 96.0, 1.0, 3.0);
}

void ApplyCardDwmAttributes(HWND hwnd, bool is_dark) {
  if (!hwnd || !::IsWindow(hwnd)) return;
  const DWORD corner_pref = kDwmCornerRound;
  ::DwmSetWindowAttribute(
      hwnd, static_cast<DWMWINDOWATTRIBUTE>(kDwmAttrWindowCornerPreference),
      &corner_pref, sizeof(corner_pref));

  const BOOL dark = is_dark ? TRUE : FALSE;
  HRESULT hr = ::DwmSetWindowAttribute(
      hwnd, static_cast<DWMWINDOWATTRIBUTE>(kDwmAttrUseImmersiveDarkMode),
      &dark, sizeof(dark));
  if (FAILED(hr)) {
    ::DwmSetWindowAttribute(
        hwnd,
        static_cast<DWMWINDOWATTRIBUTE>(kDwmAttrUseImmersiveDarkModeLegacy),
        &dark, sizeof(dark));
  }

  const CardPalette pal = GetPalette(is_dark);
  const COLORREF border_color = pal.border;
  ::DwmSetWindowAttribute(
      hwnd, static_cast<DWMWINDOWATTRIBUTE>(kDwmAttrBorderColor),
      &border_color, sizeof(border_color));
}

bool DecodeImageFileToPbgraDib(const std::wstring& path,
                               HBITMAP* out_dib,
                               int* out_width,
                               int* out_height) {
  if (path.empty() || !out_dib || !out_width || !out_height) return false;
  *out_dib = nullptr;
  *out_width = 0;
  *out_height = 0;

  const HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  const bool should_uninit = (com_hr == S_OK || com_hr == S_FALSE);

  bool ok = false;
  {
    ComPtr<IWICImagingFactory> factory;
    HRESULT hr = ::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                    CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(&factory));
    if (SUCCEEDED(hr) && factory) {
      ComPtr<IWICBitmapDecoder> decoder;
      hr = factory->CreateDecoderFromFilename(
          path.c_str(), nullptr, GENERIC_READ, WICDecodeMetadataCacheOnLoad,
          &decoder);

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
          hr = converter->Initialize(
              frame.Get(), GUID_WICPixelFormat32bppPBGRA,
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
            HDC screen_dc = ::GetDC(nullptr);
            HBITMAP dib = ::CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS,
                                             &bits, nullptr, 0);
            if (screen_dc) ::ReleaseDC(nullptr, screen_dc);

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
                ::DeleteObject(dib);
              }
            } else if (dib) {
              ::DeleteObject(dib);
            }
          }
        }
      }
    }
  }

  if (should_uninit) {
    ::CoUninitialize();
  }
  return ok;
}

class FileDropEnumFormatEtc final : public IEnumFORMATETC {
 public:
  explicit FileDropEnumFormatEtc(ULONG index = 0) : index_(index) {}

  STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) return E_POINTER;
    *ppv = nullptr;
    if (::IsEqualIID(riid, IID_IUnknown) ||
        ::IsEqualIID(riid, IID_IEnumFORMATETC)) {
      *ppv = static_cast<IEnumFORMATETC*>(this);
      AddRef();
      return S_OK;
    }
    return E_NOINTERFACE;
  }

  STDMETHODIMP_(ULONG) AddRef() override {
    return ref_count_.fetch_add(1, std::memory_order_relaxed) + 1;
  }

  STDMETHODIMP_(ULONG) Release() override {
    const ULONG next = ref_count_.fetch_sub(1, std::memory_order_acq_rel) - 1;
    if (next == 0) {
      delete this;
    }
    return next;
  }

  STDMETHODIMP Next(ULONG celt,
                    FORMATETC* rgelt,
                    ULONG* pcelt_fetched) override {
    if (!rgelt) return E_POINTER;
    if (celt > 1 && !pcelt_fetched) return E_INVALIDARG;
    if (pcelt_fetched) *pcelt_fetched = 0;
    if (celt == 0) return S_OK;
    if (index_ == 0) {
      rgelt[0] = format_;
      index_ = 1;
      if (pcelt_fetched) *pcelt_fetched = 1;
      return (celt == 1) ? S_OK : S_FALSE;
    }
    return S_FALSE;
  }

  STDMETHODIMP Skip(ULONG celt) override {
    if (celt == 0) return S_OK;
    if (index_ == 0 && celt == 1) {
      index_ = 1;
      return S_OK;
    }
    index_ = 1;
    return S_FALSE;
  }

  STDMETHODIMP Reset() override {
    index_ = 0;
    return S_OK;
  }

  STDMETHODIMP Clone(IEnumFORMATETC** ppenum) override {
    if (!ppenum) return E_POINTER;
    *ppenum = new FileDropEnumFormatEtc(index_);
    return S_OK;
  }

 private:
  ~FileDropEnumFormatEtc() = default;

  std::atomic<ULONG> ref_count_{1};
  ULONG index_ = 0;
  FORMATETC format_{CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
};

class FileDropDataObject final : public IDataObject {
 public:
  explicit FileDropDataObject(std::wstring file_path)
      : file_path_(std::move(file_path)) {}

  STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) return E_POINTER;
    *ppv = nullptr;
    if (::IsEqualIID(riid, IID_IUnknown) ||
        ::IsEqualIID(riid, IID_IDataObject)) {
      *ppv = static_cast<IDataObject*>(this);
      AddRef();
      return S_OK;
    }
    return E_NOINTERFACE;
  }

  STDMETHODIMP_(ULONG) AddRef() override {
    return ref_count_.fetch_add(1, std::memory_order_relaxed) + 1;
  }

  STDMETHODIMP_(ULONG) Release() override {
    const ULONG next = ref_count_.fetch_sub(1, std::memory_order_acq_rel) - 1;
    if (next == 0) {
      delete this;
    }
    return next;
  }

  STDMETHODIMP GetData(FORMATETC* pformatetc_in, STGMEDIUM* pmedium) override {
    if (!pformatetc_in || !pmedium) return E_INVALIDARG;
    *pmedium = {};
    if (!MatchesHdropFormat(pformatetc_in)) {
      return DV_E_FORMATETC;
    }
    if (file_path_.empty()) {
      return E_FAIL;
    }

    const size_t path_chars = file_path_.size() + 2;
    const size_t total_bytes = sizeof(DROPFILES) + path_chars * sizeof(wchar_t);
    HGLOBAL hglobal = ::GlobalAlloc(GHND, total_bytes);
    if (!hglobal) {
      return E_OUTOFMEMORY;
    }

    uint8_t* ptr = static_cast<uint8_t*>(::GlobalLock(hglobal));
    if (!ptr) {
      ::GlobalFree(hglobal);
      return E_OUTOFMEMORY;
    }

    DROPFILES* df = reinterpret_cast<DROPFILES*>(ptr);
    df->pFiles = static_cast<DWORD>(sizeof(DROPFILES));
    df->fWide = TRUE;
    wchar_t* dst = reinterpret_cast<wchar_t*>(ptr + sizeof(DROPFILES));
    std::memcpy(dst, file_path_.c_str(), file_path_.size() * sizeof(wchar_t));
    dst[file_path_.size()] = L'\0';
    dst[file_path_.size() + 1] = L'\0';

    ::GlobalUnlock(hglobal);

    pmedium->tymed = TYMED_HGLOBAL;
    pmedium->hGlobal = hglobal;
    pmedium->pUnkForRelease = nullptr;
    return S_OK;
  }

  STDMETHODIMP GetDataHere(FORMATETC*, STGMEDIUM*) override {
    return E_NOTIMPL;
  }

  STDMETHODIMP QueryGetData(FORMATETC* pformatetc) override {
    if (!pformatetc) return E_INVALIDARG;
    return MatchesHdropFormat(pformatetc) ? S_OK : DV_E_FORMATETC;
  }

  STDMETHODIMP GetCanonicalFormatEtc(FORMATETC*,
                                     FORMATETC* pformatetc_out) override {
    if (!pformatetc_out) return E_INVALIDARG;
    *pformatetc_out = {};
    return DATA_S_SAMEFORMATETC;
  }

  STDMETHODIMP SetData(FORMATETC*, STGMEDIUM*, BOOL) override {
    return E_NOTIMPL;
  }

  STDMETHODIMP EnumFormatEtc(DWORD dw_direction,
                             IEnumFORMATETC** ppenum_format_etc) override {
    if (!ppenum_format_etc) return E_POINTER;
    *ppenum_format_etc = nullptr;
    if (dw_direction != DATADIR_GET) {
      return E_NOTIMPL;
    }
    *ppenum_format_etc = new FileDropEnumFormatEtc(0);
    return S_OK;
  }

  STDMETHODIMP DAdvise(FORMATETC*, DWORD, IAdviseSink*, DWORD*) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }

  STDMETHODIMP DUnadvise(DWORD) override { return OLE_E_ADVISENOTSUPPORTED; }

  STDMETHODIMP EnumDAdvise(IEnumSTATDATA**) override {
    return OLE_E_ADVISENOTSUPPORTED;
  }

 private:
  ~FileDropDataObject() = default;

  static bool MatchesHdropFormat(const FORMATETC* fmt) {
    return fmt && fmt->cfFormat == CF_HDROP &&
           (fmt->dwAspect & DVASPECT_CONTENT) != 0 &&
           (fmt->tymed & TYMED_HGLOBAL) != 0;
  }

  std::atomic<ULONG> ref_count_{1};
  std::wstring file_path_;
};

class FileDropSource final : public IDropSource {
 public:
  FileDropSource() = default;

  STDMETHODIMP QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) return E_POINTER;
    *ppv = nullptr;
    if (::IsEqualIID(riid, IID_IUnknown) ||
        ::IsEqualIID(riid, IID_IDropSource)) {
      *ppv = static_cast<IDropSource*>(this);
      AddRef();
      return S_OK;
    }
    return E_NOINTERFACE;
  }

  STDMETHODIMP_(ULONG) AddRef() override {
    return ref_count_.fetch_add(1, std::memory_order_relaxed) + 1;
  }

  STDMETHODIMP_(ULONG) Release() override {
    const ULONG next = ref_count_.fetch_sub(1, std::memory_order_acq_rel) - 1;
    if (next == 0) {
      delete this;
    }
    return next;
  }

  STDMETHODIMP QueryContinueDrag(BOOL escape_pressed, DWORD key_state) override {
    if (escape_pressed) {
      return DRAGDROP_S_CANCEL;
    }
    if ((key_state & MK_LBUTTON) == 0) {
      return DRAGDROP_S_DROP;
    }
    return S_OK;
  }

  STDMETHODIMP GiveFeedback(DWORD) override {
    return DRAGDROP_S_USEDEFAULTCURSORS;
  }

 private:
  ~FileDropSource() = default;

  std::atomic<ULONG> ref_count_{1};
};

void FillAlphaRoundedRect(HDC dst_dc,
                          const RECT& r,
                          int radius,
                          COLORREF fill,
                          BYTE alpha,
                          COLORREF border,
                          bool draw_border) {
  if (!dst_dc || r.right <= r.left || r.bottom <= r.top) return;

  HRGN rgn = ::CreateRoundRectRgn(r.left, r.top, r.right, r.bottom, radius, radius);
  if (!rgn) return;

  BITMAPINFO bmi = {};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = 1;
  bmi.bmiHeader.biHeight = -1;
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* bits = nullptr;
  HBITMAP solid_bmp =
      ::CreateDIBSection(dst_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
  HDC src_dc = ::CreateCompatibleDC(dst_dc);
  if (solid_bmp && bits && src_dc) {
    auto* px = static_cast<uint32_t*>(bits);
    *px = (static_cast<uint32_t>(GetRValue(fill)) << 16) |
          (static_cast<uint32_t>(GetGValue(fill)) << 8) |
          static_cast<uint32_t>(GetBValue(fill));
    HGDIOBJ old_bmp = ::SelectObject(src_dc, solid_bmp);
    ::SelectClipRgn(dst_dc, rgn);
    BLENDFUNCTION bf = {};
    bf.BlendOp = AC_SRC_OVER;
    bf.BlendFlags = 0;
    bf.SourceConstantAlpha = alpha;
    bf.AlphaFormat = 0;
    ::AlphaBlend(dst_dc, r.left, r.top, r.right - r.left, r.bottom - r.top,
                 src_dc, 0, 0, 1, 1, bf);
    ::SelectClipRgn(dst_dc, nullptr);
    ::SelectObject(src_dc, old_bmp);
  }
  if (src_dc) ::DeleteDC(src_dc);
  if (solid_bmp) ::DeleteObject(solid_bmp);

  if (draw_border) {
    HBRUSH border_br = ::CreateSolidBrush(border);
    if (border_br) {
      ::FrameRgn(dst_dc, rgn, border_br, 1, 1);
      ::DeleteObject(border_br);
    }
  }
  ::DeleteObject(rgn);
}

void DrawButtonIcon(HDC hdc,
                    HitRegion kind,
                    int cx,
                    int cy,
                    double scale,
                    COLORREF color) {
  const int r = ScalePx(6, scale);
  const int stroke = (std::max)(1, static_cast<int>(std::lround(scale)));
  HPEN pen = ::CreatePen(PS_SOLID, stroke, color);
  if (!pen) return;
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  HGDIOBJ old_brush = ::SelectObject(hdc, ::GetStockObject(HOLLOW_BRUSH));

  switch (kind) {
    case HitRegion::kCopy: {
      const int off = ScalePx(2, scale);
      ::Rectangle(hdc, cx - r + off, cy - r, cx + r, cy + r - off);
      ::Rectangle(hdc, cx - r, cy - r + off, cx + r - off, cy + r);
      break;
    }
    case HitRegion::kEdit: {
      ::MoveToEx(hdc, cx - r + 1, cy + r - 1, nullptr);
      ::LineTo(hdc, cx + r - 1, cy - r + 1);
      ::MoveToEx(hdc, cx - r + 1, cy + r - 1, nullptr);
      ::LineTo(hdc, cx - r + 1, cy + r - ScalePx(4, scale));
      ::MoveToEx(hdc, cx - r + 1, cy + r - 1, nullptr);
      ::LineTo(hdc, cx - r + ScalePx(4, scale), cy + r - 1);
      break;
    }
    case HitRegion::kPin: {
      const int head = ScalePx(3, scale);
      ::Ellipse(hdc, cx - head, cy - r, cx + head, cy - r + head * 2);
      ::MoveToEx(hdc, cx, cy - r + head * 2, nullptr);
      ::LineTo(hdc, cx, cy + r);
      break;
    }
    case HitRegion::kOcr: {
      const int corner = ScalePx(3, scale);
      ::MoveToEx(hdc, cx - r, cy - r + corner, nullptr);
      ::LineTo(hdc, cx - r, cy - r);
      ::LineTo(hdc, cx - r + corner, cy - r);
      ::MoveToEx(hdc, cx + r - corner, cy - r, nullptr);
      ::LineTo(hdc, cx + r, cy - r);
      ::LineTo(hdc, cx + r, cy - r + corner);
      ::MoveToEx(hdc, cx - r, cy + r - corner, nullptr);
      ::LineTo(hdc, cx - r, cy + r);
      ::LineTo(hdc, cx - r + corner, cy + r);
      ::MoveToEx(hdc, cx + r - corner, cy + r, nullptr);
      ::LineTo(hdc, cx + r, cy + r);
      ::LineTo(hdc, cx + r, cy + r - corner);
      ::MoveToEx(hdc, cx - corner, cy - corner + 1, nullptr);
      ::LineTo(hdc, cx + corner + 1, cy - corner + 1);
      ::MoveToEx(hdc, cx, cy - corner + 1, nullptr);
      ::LineTo(hdc, cx, cy + corner);
      break;
    }
    case HitRegion::kSave: {
      ::MoveToEx(hdc, cx, cy - r, nullptr);
      ::LineTo(hdc, cx, cy + r - ScalePx(3, scale));
      const int arrow = ScalePx(3, scale);
      ::MoveToEx(hdc, cx - arrow, cy + r - ScalePx(6, scale), nullptr);
      ::LineTo(hdc, cx, cy + r - ScalePx(3, scale));
      ::LineTo(hdc, cx + arrow, cy + r - ScalePx(6, scale));
      ::MoveToEx(hdc, cx - r, cy + r - ScalePx(2, scale), nullptr);
      ::LineTo(hdc, cx - r, cy + r);
      ::LineTo(hdc, cx + r, cy + r);
      ::LineTo(hdc, cx + r, cy + r - ScalePx(2, scale));
      break;
    }
    default:
      break;
  }

  ::SelectObject(hdc, old_brush);
  ::SelectObject(hdc, old_pen);
  ::DeleteObject(pen);
}

}  // namespace

struct QuickAccessOverlayManager::CardEntry {
  HWND hwnd = nullptr;
  std::string id;
  std::wstring image_path;
  HBITMAP dib = nullptr;
  int image_width = 0;
  int image_height = 0;
  bool is_dark = false;
  double dpi_scale = 1.0;

  LONGLONG total_dismiss_ms = 0;
  LONGLONG remaining_dismiss_ms = 0;
  ULONGLONG last_tick_ms = 0;

  bool hovering = false;
  bool tracking_leave = false;
  bool lbutton_down_in_thumb = false;
  bool dragging_ole = false;
  bool ncdestroy_ran = false;
  POINT drag_start_pt = {0, 0};
  HitRegion hovered_hit = HitRegion::kNone;
  HitRegion pressed_hit = HitRegion::kNone;

  bool feedback_active = false;
  std::wstring feedback_text;
  ULONGLONG feedback_until_ms = 0;

  HFONT font_label = nullptr;
  HFONT font_badge = nullptr;

  std::shared_ptr<bool> alive = std::make_shared<bool>(true);
  ActionCallback on_action;

  ~CardEntry() {
    CleanupGdiResources();
  }

  void CleanupGdiResources() {
    if (dib) {
      ::DeleteObject(dib);
      dib = nullptr;
    }
    if (font_label) {
      ::DeleteObject(font_label);
      font_label = nullptr;
    }
    if (font_badge) {
      ::DeleteObject(font_badge);
      font_badge = nullptr;
    }
  }

  void CreateFonts() {
    if (font_label) {
      ::DeleteObject(font_label);
      font_label = nullptr;
    }
    if (font_badge) {
      ::DeleteObject(font_badge);
      font_badge = nullptr;
    }
    font_label = ::CreateFontW(
        -ScalePx(11, dpi_scale), 0, 0, 0, FW_MEDIUM, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    font_badge = ::CreateFontW(
        -ScalePx(11, dpi_scale), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
  }
};

namespace {

using CardEntryPtr = std::shared_ptr<QuickAccessOverlayManager::CardEntry>;

struct CardLayout {
  RECT preview_rect{};
  RECT close_rect{};
  RECT btn_rects[5]{};
  RECT progress_rect{};
};

CardLayout ComputeCardLayout(const RECT& client_rect, double scale) {
  CardLayout layout = {};
  const int width = static_cast<int>(client_rect.right - client_rect.left);
  const int height = static_cast<int>(client_rect.bottom - client_rect.top);
  const int pad = ScalePx(kCardPaddingDip, scale);
  const int preview_w = (std::max)(1, (std::min)(ScalePx(kPreviewWidthDip, scale),
                                                  width - pad * 2));
  const int preview_h = (std::max)(1, (std::min)(ScalePx(kPreviewHeightDip, scale),
                                                  height - pad * 2));

  layout.preview_rect = {pad, pad, pad + preview_w, pad + preview_h};

  const int close_size = ScalePx(kCloseSizeDip, scale);
  const int close_inset = ScalePx(kCloseInsetDip, scale);
  layout.close_rect = {
      layout.preview_rect.right - close_inset - close_size,
      layout.preview_rect.top + close_inset,
      layout.preview_rect.right - close_inset,
      layout.preview_rect.top + close_inset + close_size,
  };

  const int bar_h = (std::max)(2, ScalePx(2, scale));
  layout.progress_rect = {0, (std::max)(0, height - bar_h), width, height};

  const int strip_top = layout.preview_rect.bottom + ScalePx(8, scale);
  const int strip_bottom =
      (std::max)(strip_top + 1, layout.progress_rect.top - ScalePx(6, scale));
  const int gap = ScalePx(4, scale);
  const int avail_w = preview_w - gap * 4;
  const int btn_w = (std::max)(1, avail_w / 5);
  const int total_btn_w = btn_w * 5 + gap * 4;
  const int start_x = layout.preview_rect.left + (preview_w - total_btn_w) / 2;

  for (int i = 0; i < 5; ++i) {
    const int bx = start_x + i * (btn_w + gap);
    layout.btn_rects[i] = {bx, strip_top, bx + btn_w, strip_bottom};
  }
  return layout;
}

HitRegion HitTestCard(const CardLayout& layout, POINT pt) {
  if (::PtInRect(&layout.close_rect, pt)) {
    return HitRegion::kClose;
  }
  if (::PtInRect(&layout.preview_rect, pt)) {
    return HitRegion::kPreview;
  }
  constexpr HitRegion kButtons[5] = {
      HitRegion::kCopy, HitRegion::kEdit, HitRegion::kPin,
      HitRegion::kOcr,  HitRegion::kSave,
  };
  for (int i = 0; i < 5; ++i) {
    if (::PtInRect(&layout.btn_rects[i], pt)) {
      return kButtons[i];
    }
  }
  return HitRegion::kNone;
}

const char* ActionNameForHit(HitRegion hit) {
  switch (hit) {
    case HitRegion::kClose:
      return "dismissed";
    case HitRegion::kCopy:
      return "copy";
    case HitRegion::kEdit:
      return "edit";
    case HitRegion::kPin:
      return "pin";
    case HitRegion::kOcr:
      return "ocr";
    case HitRegion::kSave:
      return "save";
    default:
      return nullptr;
  }
}

void PaintCard(HWND hwnd, QuickAccessOverlayManager::CardEntry* state) {
  PAINTSTRUCT ps = {};
  HDC hdc = ::BeginPaint(hwnd, &ps);
  RECT client_rect = {};
  ::GetClientRect(hwnd, &client_rect);
  const int dst_w = static_cast<int>(client_rect.right - client_rect.left);
  const int dst_h = static_cast<int>(client_rect.bottom - client_rect.top);
  if (dst_w <= 0 || dst_h <= 0) {
    ::EndPaint(hwnd, &ps);
    return;
  }

  HDC mem_dc = ::CreateCompatibleDC(hdc);
  HBITMAP mem_bmp = ::CreateCompatibleBitmap(hdc, dst_w, dst_h);
  if (!mem_dc || !mem_bmp) {
    if (mem_dc) ::DeleteDC(mem_dc);
    if (mem_bmp) ::DeleteObject(mem_bmp);
    ::EndPaint(hwnd, &ps);
    return;
  }
  HGDIOBJ old_mem_bmp = ::SelectObject(mem_dc, mem_bmp);

  const CardPalette pal = GetPalette(state->is_dark);
  const CardLayout layout = ComputeCardLayout(client_rect, state->dpi_scale);

  // Card background and crisp monochrome border.
  HBRUSH surface_br = ::CreateSolidBrush(pal.surface);
  if (surface_br) {
    ::FillRect(mem_dc, &client_rect, surface_br);
    ::DeleteObject(surface_br);
  }

  // Preview frame background.
  HBRUSH preview_br = ::CreateSolidBrush(pal.preview_bg);
  if (preview_br) {
    ::FillRect(mem_dc, &layout.preview_rect, preview_br);
    ::DeleteObject(preview_br);
  }

  // Aspect-fit thumbnail via StretchBlt HALFTONE.
  if (state->dib && state->image_width > 0 && state->image_height > 0) {
    const int pw = static_cast<int>(layout.preview_rect.right -
                                    layout.preview_rect.left);
    const int ph = static_cast<int>(layout.preview_rect.bottom -
                                    layout.preview_rect.top);
    const double sx = static_cast<double>(pw) / static_cast<double>(state->image_width);
    const double sy = static_cast<double>(ph) / static_cast<double>(state->image_height);
    const double fit = (std::min)(sx, sy);
    const int draw_w = (std::max)(1, static_cast<int>(std::lround(state->image_width * fit)));
    const int draw_h = (std::max)(1, static_cast<int>(std::lround(state->image_height * fit)));
    const int draw_x = static_cast<int>(layout.preview_rect.left) + (pw - draw_w) / 2;
    const int draw_y = static_cast<int>(layout.preview_rect.top) + (ph - draw_h) / 2;

    HDC src_dc = ::CreateCompatibleDC(mem_dc);
    if (src_dc) {
      HGDIOBJ old_src_bmp = ::SelectObject(src_dc, state->dib);
      const int old_mode = ::SetStretchBltMode(mem_dc, HALFTONE);
      ::SetBrushOrgEx(mem_dc, 0, 0, nullptr);
      ::StretchBlt(mem_dc, draw_x, draw_y, draw_w, draw_h, src_dc, 0, 0,
                   state->image_width, state->image_height, SRCCOPY);
      ::SetStretchBltMode(mem_dc, old_mode);
      ::SelectObject(src_dc, old_src_bmp);
      ::DeleteDC(src_dc);
    }
  }

  // Subtle border around preview container.
  HPEN preview_pen = ::CreatePen(PS_SOLID, 1, pal.border);
  if (preview_pen) {
    HGDIOBJ old_pen = ::SelectObject(mem_dc, preview_pen);
    HGDIOBJ old_brush = ::SelectObject(mem_dc, ::GetStockObject(HOLLOW_BRUSH));
    ::Rectangle(mem_dc, layout.preview_rect.left, layout.preview_rect.top,
                layout.preview_rect.right, layout.preview_rect.bottom);
    ::SelectObject(mem_dc, old_brush);
    ::SelectObject(mem_dc, old_pen);
    ::DeleteObject(preview_pen);
  }

  // Hover-visible translucent close chip in top-right of thumbnail.
  if (state->hovering) {
    const bool close_hot = (state->hovered_hit == HitRegion::kClose ||
                            state->pressed_hit == HitRegion::kClose);
    const BYTE close_alpha = close_hot ? 240 : 205;
    const int close_radius = ScalePx(11, state->dpi_scale);
    FillAlphaRoundedRect(mem_dc, layout.close_rect, close_radius,
                         RGB(0x18, 0x18, 0x18), close_alpha,
                         RGB(0x52, 0x52, 0x52), true);

    const int x_stroke = (std::max)(1, ScalePx(2, state->dpi_scale));
    HPEN x_pen = ::CreatePen(PS_SOLID, x_stroke, RGB(0xF5, 0xF5, 0xF5));
    if (x_pen) {
      HGDIOBJ old_pen = ::SelectObject(mem_dc, x_pen);
      const int inset = ScalePx(7, state->dpi_scale);
      ::MoveToEx(mem_dc, layout.close_rect.left + inset,
                 layout.close_rect.top + inset, nullptr);
      ::LineTo(mem_dc, layout.close_rect.right - inset,
               layout.close_rect.bottom - inset);
      ::MoveToEx(mem_dc, layout.close_rect.right - inset,
                 layout.close_rect.top + inset, nullptr);
      ::LineTo(mem_dc, layout.close_rect.left + inset,
               layout.close_rect.bottom - inset);
      ::SelectObject(mem_dc, old_pen);
      ::DeleteObject(x_pen);
    }
  }

  // Inline translucent feedback pill overlaid near bottom of thumbnail.
  if (state->feedback_active && !state->feedback_text.empty()) {
    HGDIOBJ old_font =
        state->font_badge ? ::SelectObject(mem_dc, state->font_badge) : nullptr;
    RECT measure_rc = {0, 0, 0, 0};
    ::DrawTextW(mem_dc, state->feedback_text.c_str(), -1, &measure_rc,
                DT_CALCRECT | DT_SINGLELINE);
    const int text_w = static_cast<int>(measure_rc.right - measure_rc.left);
    const int text_h = static_cast<int>(measure_rc.bottom - measure_rc.top);
    const int pill_pad_x = ScalePx(10, state->dpi_scale);
    const int pill_pad_y = ScalePx(4, state->dpi_scale);
    const int max_pill_w =
        static_cast<int>(layout.preview_rect.right - layout.preview_rect.left) -
        ScalePx(16, state->dpi_scale);
    const int pill_w = (std::min)(max_pill_w, text_w + pill_pad_x * 2);
    const int pill_h = text_h + pill_pad_y * 2;
    const int pill_x = static_cast<int>(layout.preview_rect.left) +
                       (static_cast<int>(layout.preview_rect.right -
                                         layout.preview_rect.left) -
                        pill_w) /
                           2;
    const int pill_y = static_cast<int>(layout.preview_rect.bottom) - pill_h -
                       ScalePx(8, state->dpi_scale);
    RECT pill_rc = {pill_x, pill_y, pill_x + pill_w, pill_y + pill_h};
    FillAlphaRoundedRect(mem_dc, pill_rc, ScalePx(12, state->dpi_scale),
                         pal.badge_fill, 232, pal.border, false);

    ::SetBkMode(mem_dc, TRANSPARENT);
    ::SetTextColor(mem_dc, pal.badge_text);
    ::DrawTextW(mem_dc, state->feedback_text.c_str(), -1, &pill_rc,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
    if (old_font) {
      ::SelectObject(mem_dc, old_font);
    }
  }

  // Bottom 5-button action strip.
  constexpr const wchar_t* kLabels[5] = {L"Copy", L"Edit", L"Pin", L"OCR",
                                         L"Save"};
  constexpr HitRegion kKinds[5] = {
      HitRegion::kCopy, HitRegion::kEdit, HitRegion::kPin,
      HitRegion::kOcr,  HitRegion::kSave,
  };

  HGDIOBJ old_label_font =
      state->font_label ? ::SelectObject(mem_dc, state->font_label) : nullptr;
  ::SetBkMode(mem_dc, TRANSPARENT);
  const int btn_radius = ScalePx(6, state->dpi_scale);

  for (int i = 0; i < 5; ++i) {
    const RECT& br = layout.btn_rects[i];
    const bool is_pressed = (state->pressed_hit == kKinds[i]);
    const bool is_hovered = (state->hovered_hit == kKinds[i]);
    if (is_pressed || is_hovered) {
      const COLORREF bg = is_pressed ? pal.press_fill : pal.hover_fill;
      HBRUSH fill_br = ::CreateSolidBrush(bg);
      HPEN fill_pen = ::CreatePen(PS_SOLID, 1, bg);
      if (fill_br && fill_pen) {
        HGDIOBJ prev_br = ::SelectObject(mem_dc, fill_br);
        HGDIOBJ prev_pen = ::SelectObject(mem_dc, fill_pen);
        ::RoundRect(mem_dc, br.left, br.top, br.right, br.bottom, btn_radius,
                    btn_radius);
        ::SelectObject(mem_dc, prev_pen);
        ::SelectObject(mem_dc, prev_br);
      }
      if (fill_br) ::DeleteObject(fill_br);
      if (fill_pen) ::DeleteObject(fill_pen);
    }

    const int bw = static_cast<int>(br.right - br.left);
    const int bh = static_cast<int>(br.bottom - br.top);
    const int icon_cx = static_cast<int>(br.left) + bw / 2;
    const int icon_cy = static_cast<int>(br.top) + ScalePx(13, state->dpi_scale);
    DrawButtonIcon(mem_dc, kKinds[i], icon_cx, icon_cy, state->dpi_scale,
                   pal.ink);

    RECT label_rc = {br.left + 2, static_cast<LONG>(br.top + bh / 2), br.right - 2,
                     br.bottom - ScalePx(3, state->dpi_scale)};
    ::SetTextColor(mem_dc, (is_hovered || is_pressed) ? pal.ink : pal.ink_muted);
    ::DrawTextW(mem_dc, kLabels[i], -1, &label_rc,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS);
  }
  if (old_label_font) {
    ::SelectObject(mem_dc, old_label_font);
  }

  // Bottom 2px monochrome countdown progress bar.
  if (state->total_dismiss_ms > 0) {
    HBRUSH track_br = ::CreateSolidBrush(pal.track_bg);
    if (track_br) {
      ::FillRect(mem_dc, &layout.progress_rect, track_br);
      ::DeleteObject(track_br);
    }
    const double frac = std::clamp(
        static_cast<double>(state->remaining_dismiss_ms) /
            static_cast<double>(state->total_dismiss_ms),
        0.0, 1.0);
    const int fill_w = static_cast<int>(std::lround(dst_w * frac));
    if (fill_w > 0) {
      RECT fill_rc = {0, layout.progress_rect.top, fill_w,
                      layout.progress_rect.bottom};
      HBRUSH bar_br = ::CreateSolidBrush(pal.ink_muted);
      if (bar_br) {
        ::FillRect(mem_dc, &fill_rc, bar_br);
        ::DeleteObject(bar_br);
      }
    }
  }

  // Outer 1px card border so Windows 10 and 11 both have crisp edges.
  HPEN card_pen = ::CreatePen(PS_SOLID, 1, pal.border);
  if (card_pen) {
    HGDIOBJ old_pen = ::SelectObject(mem_dc, card_pen);
    HGDIOBJ old_brush = ::SelectObject(mem_dc, ::GetStockObject(HOLLOW_BRUSH));
    ::Rectangle(mem_dc, 0, 0, dst_w, dst_h);
    ::SelectObject(mem_dc, old_brush);
    ::SelectObject(mem_dc, old_pen);
    ::DeleteObject(card_pen);
  }

  ::BitBlt(hdc, 0, 0, dst_w, dst_h, mem_dc, 0, 0, SRCCOPY);
  ::SelectObject(mem_dc, old_mem_bmp);
  ::DeleteObject(mem_bmp);
  ::DeleteDC(mem_dc);
  ::EndPaint(hwnd, &ps);
}

LRESULT CALLBACK QuickAccessCardWndProc(HWND hwnd,
                                          UINT msg,
                                          WPARAM wparam,
                                          LPARAM lparam) {
  auto* ref = reinterpret_cast<CardEntryPtr*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));

  if (msg == WM_NCCREATE) {
    const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return ::DefWindowProcW(hwnd, msg, wparam, lparam);
  }

  if (!ref || !(*ref)) {
    return ::DefWindowProcW(hwnd, msg, wparam, lparam);
  }

  // Hold a strong ref on the stack so re-entrant DestroyWindow (e.g. inside DoDragDrop) cannot free state early.
  CardEntryPtr state = *ref;

  switch (msg) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;

    case WM_ERASEBKGND:
      return 1;

    case WM_MOUSEMOVE: {
      const POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      if (!state->tracking_leave) {
        TRACKMOUSEEVENT tme = {};
        tme.cbSize = sizeof(tme);
        tme.dwFlags = TME_LEAVE;
        tme.hwndTrack = hwnd;
        state->tracking_leave = (::TrackMouseEvent(&tme) != FALSE);
      }

      if (state->lbutton_down_in_thumb && !state->dragging_ole &&
          (wparam & MK_LBUTTON) != 0) {
        const int thresh_x = (std::max)(ScalePx(kDragThresholdDip, state->dpi_scale),
                                        ::GetSystemMetrics(SM_CXDRAG));
        const int thresh_y = (std::max)(ScalePx(kDragThresholdDip, state->dpi_scale),
                                        ::GetSystemMetrics(SM_CYDRAG));
        if (std::abs(pt.x - state->drag_start_pt.x) >= thresh_x ||
            std::abs(pt.y - state->drag_start_pt.y) >= thresh_y) {
          state->lbutton_down_in_thumb = false;
          state->dragging_ole = true;
          if (::GetCapture() == hwnd) {
            ::ReleaseCapture();
          }

          std::shared_ptr<bool> alive = state->alive;
          const std::wstring drag_path = state->image_path;
          const HRESULT ole_hr = ::OleInitialize(nullptr);
          const bool should_uninit_ole =
              (ole_hr == S_OK || ole_hr == S_FALSE);

          DWORD effect = DROPEFFECT_NONE;
          HRESULT drag_hr = DRAGDROP_S_CANCEL;
          {
            ComPtr<IDataObject> data_obj;
            data_obj.Attach(new FileDropDataObject(drag_path));
            ComPtr<IDropSource> drop_src;
            drop_src.Attach(new FileDropSource());
            drag_hr = ::DoDragDrop(data_obj.Get(), drop_src.Get(),
                                   DROPEFFECT_COPY, &effect);
          }

          if (should_uninit_ole) {
            ::OleUninitialize();
          }

          // DoDragDrop pumps messages; abort safely if Flutter dismissed or closed the card mid-drag.
          if (!(*alive)) {
            return 0;
          }

          state->dragging_ole = false;
          state->last_tick_ms = ::GetTickCount64();
          if (drag_hr != DRAGDROP_S_CANCEL && effect != DROPEFFECT_NONE) {
            auto cb = state->on_action;
            const std::string card_id = state->id;
            if (cb) {
              cb(card_id, "dismissed");
            }
            return 0;
          }

          // Re-sync hover state and TME_LEAVE tracking after OLE releases mouse capture.
          state->tracking_leave = false;
          POINT cur_pt = {};
          RECT win_rc = {};
          if (::GetCursorPos(&cur_pt) && ::GetWindowRect(hwnd, &win_rc)) {
            if (!::PtInRect(&win_rc, cur_pt)) {
              state->hovering = false;
              state->hovered_hit = HitRegion::kNone;
              if (state->total_dismiss_ms > 0) {
                state->remaining_dismiss_ms = (std::max)(
                    state->remaining_dismiss_ms, kHoverLeaveMinGraceMs);
              }
              ::InvalidateRect(hwnd, nullptr, FALSE);
            } else {
              state->hovering = true;
              TRACKMOUSEEVENT tme = {};
              tme.cbSize = sizeof(tme);
              tme.dwFlags = TME_LEAVE;
              tme.hwndTrack = hwnd;
              state->tracking_leave = (::TrackMouseEvent(&tme) != FALSE);
              ::InvalidateRect(hwnd, nullptr, FALSE);
            }
          }
          return 0;
        }
      }

      RECT client_rc = {};
      ::GetClientRect(hwnd, &client_rc);
      const CardLayout layout = ComputeCardLayout(client_rc, state->dpi_scale);
      const HitRegion next_hover = HitTestCard(layout, pt);
      if (!state->hovering || state->hovered_hit != next_hover) {
        state->hovering = true;
        state->hovered_hit = next_hover;
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_MOUSELEAVE: {
      state->tracking_leave = false;
      state->hovering = false;
      state->hovered_hit = HitRegion::kNone;
      state->pressed_hit = HitRegion::kNone;
      if (state->total_dismiss_ms > 0) {
        state->remaining_dismiss_ms =
            (std::max)(state->remaining_dismiss_ms, kHoverLeaveMinGraceMs);
      }
      state->last_tick_ms = ::GetTickCount64();
      ::InvalidateRect(hwnd, nullptr, FALSE);
      return 0;
    }

    case WM_LBUTTONDOWN: {
      const POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      RECT client_rc = {};
      ::GetClientRect(hwnd, &client_rc);
      const CardLayout layout = ComputeCardLayout(client_rc, state->dpi_scale);
      const HitRegion hit = HitTestCard(layout, pt);
      if (hit == HitRegion::kPreview) {
        state->lbutton_down_in_thumb = true;
        state->drag_start_pt = pt;
        ::SetCapture(hwnd);
      } else if (hit != HitRegion::kNone) {
        state->pressed_hit = hit;
        ::SetCapture(hwnd);
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_LBUTTONUP: {
      const POINT pt = {GET_X_LPARAM(lparam), GET_Y_LPARAM(lparam)};
      if (::GetCapture() == hwnd) {
        ::ReleaseCapture();
      }
      RECT client_rc = {};
      ::GetClientRect(hwnd, &client_rc);
      const CardLayout layout = ComputeCardLayout(client_rc, state->dpi_scale);
      const HitRegion release_hit = HitTestCard(layout, pt);

      if (state->lbutton_down_in_thumb) {
        state->lbutton_down_in_thumb = false;
        if (release_hit == HitRegion::kPreview && state->on_action) {
          auto cb = state->on_action;
          const std::string card_id = state->id;
          cb(card_id, "edit");
        }
        return 0;
      }

      if (state->pressed_hit != HitRegion::kNone) {
        const HitRegion pressed = state->pressed_hit;
        state->pressed_hit = HitRegion::kNone;
        ::InvalidateRect(hwnd, nullptr, FALSE);
        if (pressed == release_hit) {
          const char* action = ActionNameForHit(pressed);
          if (action && state->on_action) {
            auto cb = state->on_action;
            const std::string card_id = state->id;
            cb(card_id, action);
          }
        }
      }
      return 0;
    }

    case WM_CAPTURECHANGED: {
      state->lbutton_down_in_thumb = false;
      if (state->pressed_hit != HitRegion::kNone) {
        state->pressed_hit = HitRegion::kNone;
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_TIMER: {
      if (wparam != kTimerIdTick) break;
      const ULONGLONG now = ::GetTickCount64();
      const LONGLONG dt = (now >= state->last_tick_ms)
                              ? static_cast<LONGLONG>(now - state->last_tick_ms)
                              : 0LL;
      state->last_tick_ms = now;

      bool need_repaint = false;
      if (state->feedback_active && now >= state->feedback_until_ms) {
        state->feedback_active = false;
        state->feedback_text.clear();
        need_repaint = true;
      }

      if (state->total_dismiss_ms > 0 && !state->hovering &&
          !state->dragging_ole) {
        state->remaining_dismiss_ms -= dt;
        need_repaint = true;
        if (state->remaining_dismiss_ms <= 0) {
          state->remaining_dismiss_ms = 0;
          ::KillTimer(hwnd, kTimerIdTick);
          if (state->on_action) {
            auto cb = state->on_action;
            const std::string card_id = state->id;
            cb(card_id, "dismissed");
          }
          return 0;
        }
      }

      if (need_repaint) {
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_PAINT:
      PaintCard(hwnd, state.get());
      return 0;

    case WM_DESTROY:
      ::KillTimer(hwnd, kTimerIdTick);
      return 0;

    case WM_NCDESTROY: {
      *state->alive = false;
      state->ncdestroy_ran = true;
      ::KillTimer(hwnd, kTimerIdTick);
      state->CleanupGdiResources();
      state->hwnd = nullptr;
      ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      delete ref;
      return ::DefWindowProcW(hwnd, msg, wparam, lparam);
    }

    default:
      break;
  }

  return ::DefWindowProcW(hwnd, msg, wparam, lparam);
}

bool EnsureQuickAccessWindowClassRegistered(bool* registered_flag) {
  if (*registered_flag) return true;
  WNDCLASSEXW wc = {};
  wc.cbSize = sizeof(wc);
  wc.style = CS_HREDRAW | CS_VREDRAW;
  wc.lpfnWndProc = QuickAccessCardWndProc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  wc.hbrBackground = nullptr;
  wc.lpszClassName = kQuickAccessClassName;
  if (!::RegisterClassExW(&wc) &&
      ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }
  *registered_flag = true;
  return true;
}

void ApplyFeedbackToCard(QuickAccessOverlayManager::CardEntry* entry,
                         const std::wstring& message) {
  if (!entry || message.empty()) return;
  entry->feedback_text = message;
  entry->feedback_active = true;
  entry->feedback_until_ms = ::GetTickCount64() + kFeedbackDurationMs;
  if (entry->hwnd && ::IsWindow(entry->hwnd)) {
    ::InvalidateRect(entry->hwnd, nullptr, FALSE);
  }
}

}  // namespace

QuickAccessOverlayManager::QuickAccessOverlayManager(ActionCallback callback)
    : callback_(std::move(callback)) {}

QuickAccessOverlayManager::~QuickAccessOverlayManager() {
  shutting_down_ = true;
  if (alive_) {
    *alive_ = false;
  }
  DismissAll(false);
}

bool QuickAccessOverlayManager::ShowCard(const QuickAccessCardSpec& spec) {
  if (shutting_down_ || spec.id.empty() || spec.image_path.empty()) {
    return false;
  }
  if (!EnsureQuickAccessWindowClassRegistered(&class_registered_)) {
    return false;
  }

  HBITMAP dib = nullptr;
  int img_w = 0;
  int img_h = 0;
  if (!DecodeImageFileToPbgraDib(spec.image_path, &dib, &img_w, &img_h) ||
      !dib || img_w <= 0 || img_h <= 0) {
    if (dib) ::DeleteObject(dib);
    return false;
  }

  // Replace existing card with the same id without emitting a dismiss event.
  DismissCard(spec.id, false);

  POINT cursor = {};
  if (!::GetCursorPos(&cursor)) {
    cursor.x = 0;
    cursor.y = 0;
  }
  HMONITOR monitor = ::MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {};
  mi.cbSize = sizeof(mi);
  RECT work_rect = {0, 0, 1280, 720};
  if (monitor && ::GetMonitorInfoW(monitor, &mi)) {
    work_rect = mi.rcWork;
  } else {
    ::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work_rect, 0);
  }

  anchor_monitor_ = monitor;
  anchor_work_left_ = work_rect.left;
  anchor_work_top_ = work_rect.top;
  anchor_work_right_ = work_rect.right;
  anchor_work_bottom_ = work_rect.bottom;
  anchor_dpi_ = QueryMonitorDpi(monitor);

  const int cap = (std::max)(1, spec.max_visible_cards);
  std::shared_ptr<bool> mgr_alive = alive_;
  while (static_cast<int>(cards_.size()) >= cap) {
    CardEntryPtr oldest = cards_.front();
    cards_.erase(cards_.begin());
    if (oldest && oldest->alive) {
      *oldest->alive = false;
    }
    if (oldest && oldest->hwnd && ::IsWindow(oldest->hwnd)) {
      ::DestroyWindow(oldest->hwnd);
    }
    if (oldest && callback_) {
      ActionCallback cb = callback_;
      cb(oldest->id, "dismissed");
      if (!(*mgr_alive) || shutting_down_) {
        ::DeleteObject(dib);
        return false;
      }
    }
  }

  const double dpi_scale = DpiToScale(anchor_dpi_);
  const int card_w = ScalePx(kCardWidthDip, dpi_scale);
  const int card_h = ScalePx(kCardHeightDip, dpi_scale);
  const int inset = ScalePx(kScreenInsetDip, dpi_scale);
  const int init_x = static_cast<int>(work_rect.right) - inset - card_w;
  const int init_y = static_cast<int>(work_rect.bottom) - inset - card_h;

  auto entry = std::make_shared<CardEntry>();
  entry->id = spec.id;
  entry->image_path = spec.image_path;
  entry->dib = dib;
  entry->image_width = img_w;
  entry->image_height = img_h;
  entry->is_dark = spec.is_dark;
  entry->dpi_scale = dpi_scale;
  entry->total_dismiss_ms =
      spec.auto_dismiss_seconds > 0
          ? static_cast<LONGLONG>(spec.auto_dismiss_seconds) * 1000LL
          : 0LL;
  entry->remaining_dismiss_ms = entry->total_dismiss_ms;
  entry->last_tick_ms = ::GetTickCount64();
  entry->CreateFonts();
  entry->on_action = [this, mgr_alive](const std::string& card_id,
                                       const std::string& action) {
    if (!(*mgr_alive)) return;
    HandleCardAction(card_id, action);
  };

  if (!spec.initial_badge.empty()) {
    ApplyFeedbackToCard(entry.get(), spec.initial_badge);
  }

  const std::wstring window_title =
      spec.title.empty() ? L"SnipSnap Quick Access" : spec.title;
  auto* window_ref = new CardEntryPtr(entry);
  HWND hwnd = ::CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      kQuickAccessClassName, window_title.c_str(), WS_POPUP, init_x, init_y,
      card_w, card_h, nullptr, nullptr, ::GetModuleHandleW(nullptr),
      window_ref);
  if (!hwnd) {
    if (!entry->ncdestroy_ran) {
      delete window_ref;
    }
    return false;
  }

  entry->hwnd = hwnd;
  const UINT window_dpi = QueryWindowDpi(hwnd, anchor_dpi_);
  if (window_dpi != anchor_dpi_) {
    entry->dpi_scale = DpiToScale(window_dpi);
    entry->CreateFonts();
  }

  ApplyCardDwmAttributes(hwnd, entry->is_dark);
  cards_.push_back(entry);
  RelayoutCards();
  ::ShowWindow(hwnd, SW_SHOWNOACTIVATE);
  ::SetTimer(hwnd, kTimerIdTick, kTimerIntervalMs, nullptr);
  return true;
}

void QuickAccessOverlayManager::DismissCard(const std::string& id,
                                            bool notify_dart) {
  auto it = std::find_if(cards_.begin(), cards_.end(),
                         [&](const CardEntryPtr& entry) {
                           return entry && entry->id == id;
                         });
  if (it == cards_.end()) return;

  CardEntryPtr target = *it;
  cards_.erase(it);

  if (target && target->alive) {
    *target->alive = false;
  }
  if (target && target->hwnd && ::IsWindow(target->hwnd)) {
    ::DestroyWindow(target->hwnd);
  }

  RelayoutCards();

  if (notify_dart && !shutting_down_ && callback_) {
    ActionCallback cb = callback_;
    cb(id, "dismissed");
  }
}

void QuickAccessOverlayManager::DismissAll(bool notify_dart) {
  if (cards_.empty()) return;
  std::vector<CardEntryPtr> snapshot = std::move(cards_);
  cards_.clear();

  for (const CardEntryPtr& entry : snapshot) {
    if (!entry) continue;
    if (entry->alive) {
      *entry->alive = false;
    }
    if (entry->hwnd && ::IsWindow(entry->hwnd)) {
      ::DestroyWindow(entry->hwnd);
    }
  }

  if (notify_dart && !shutting_down_ && callback_) {
    std::shared_ptr<bool> mgr_alive = alive_;
    ActionCallback cb = callback_;
    for (const CardEntryPtr& entry : snapshot) {
      if (!entry) continue;
      cb(entry->id, "dismissed");
      if (!(*mgr_alive) || shutting_down_) {
        break;
      }
    }
  }
}

void QuickAccessOverlayManager::ShowFeedback(const std::string& id,
                                             const std::wstring& message) {
  if (shutting_down_ || id.empty() || message.empty()) return;
  for (const CardEntryPtr& entry : cards_) {
    if (entry && entry->id == id) {
      ApplyFeedbackToCard(entry.get(), message);
      break;
    }
  }
}

void QuickAccessOverlayManager::SetTheme(bool is_dark) {
  if (shutting_down_) return;
  for (const CardEntryPtr& entry : cards_) {
    if (!entry) continue;
    if (entry->is_dark != is_dark) {
      entry->is_dark = is_dark;
      ApplyCardDwmAttributes(entry->hwnd, is_dark);
      if (entry->hwnd && ::IsWindow(entry->hwnd)) {
        ::InvalidateRect(entry->hwnd, nullptr, FALSE);
      }
    }
  }
}

void QuickAccessOverlayManager::RelayoutCards() {
  if (cards_.empty()) return;

  RECT work_rect = {anchor_work_left_, anchor_work_top_, anchor_work_right_,
                    anchor_work_bottom_};
  HMONITOR monitor = reinterpret_cast<HMONITOR>(anchor_monitor_);
  if (monitor) {
    MONITORINFO mi = {};
    mi.cbSize = sizeof(mi);
    if (::GetMonitorInfoW(monitor, &mi)) {
      work_rect = mi.rcWork;
    }
  }

  const size_t total = cards_.size();
  for (size_t idx = 0; idx < total; ++idx) {
    const CardEntryPtr& entry = cards_[idx];
    if (!entry || !entry->hwnd || !::IsWindow(entry->hwnd)) continue;

    const double scale = entry->dpi_scale;
    const int card_w = ScalePx(kCardWidthDip, scale);
    const int card_h = ScalePx(kCardHeightDip, scale);
    const int inset = ScalePx(kScreenInsetDip, scale);
    const int gap = ScalePx(kCardGapDip, scale);
    const int index_from_bottom = static_cast<int>(total - 1 - idx);

    const int target_x = static_cast<int>(work_rect.right) - inset - card_w;
    const int raw_y = static_cast<int>(work_rect.bottom) - inset - card_h -
                      index_from_bottom * (card_h + gap);
    const int target_y = (std::max)(static_cast<int>(work_rect.top), raw_y);

    ::SetWindowPos(entry->hwnd, HWND_TOPMOST, target_x, target_y, card_w, card_h,
                   SWP_NOACTIVATE);
  }
}

void QuickAccessOverlayManager::HandleCardAction(const std::string& id,
                                                 const std::string& action) {
  if (shutting_down_) return;
  if (action == "dismissed") {
    DismissCard(id, true);
    return;
  }
  if (callback_) {
    ActionCallback cb = callback_;
    cb(id, action);
  }
}
