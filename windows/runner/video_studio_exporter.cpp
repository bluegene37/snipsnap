// Gene - Dec, 26, 2026: native Windows Video Studio compositor using Media Foundation, WIC, and GDI AlphaBlend
#include "video_studio_exporter.h"

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif

#include <windows.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <shlobj.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace {

using Microsoft::WRL::ComPtr;

constexpr double kEaseInMs = 380.0;
constexpr double kEaseOutMs = 460.0;
constexpr double kPanDurationMs = 300.0;
constexpr int64_t kKeystrokeHoldMs = 1200;
constexpr double kKeystrokeFadeInMs = 120.0;
constexpr double kKeystrokeFadeOutMs = 220.0;

struct NormalizedRect {
  double left = 0.0;
  double top = 0.0;
  double width = 1.0;
  double height = 1.0;
};

struct ActiveKeystrokeBadge {
  const StudioKeystrokeEvent* event = nullptr;
  double opacity = 1.0;
};

std::wstring Utf8ToWideLocal(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int count = ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(),
                                    static_cast<int>(utf8.size()), nullptr, 0);
  if (count <= 0) return std::wstring();
  std::wstring wide(static_cast<size_t>(count), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        wide.data(), count);
  return wide;
}

void EnsureParentDirectoryExists(const std::wstring& file_path) {
  const size_t sep = file_path.find_last_of(L"\\/");
  if (sep == std::wstring::npos || sep == 0) return;
  std::wstring dir = file_path.substr(0, sep);
  ::SHCreateDirectoryExW(nullptr, dir.c_str(), nullptr);
}

ComPtr<IMFAttributes> CreateStudioMfAttributes(bool enable_video_proc,
                                               bool enable_hardware) {
  ComPtr<IMFAttributes> attrs;
  UINT32 count = (enable_video_proc ? 1U : 0U) + (enable_hardware ? 1U : 0U);
  if (count == 0) return attrs;
  if (SUCCEEDED(::MFCreateAttributes(&attrs, count)) && attrs) {
    if (enable_hardware) {
      attrs->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS, TRUE);
    }
    if (enable_video_proc) {
      attrs->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
    }
  }
  return attrs;
}

double Smoothstep(double t) {
  if (!std::isfinite(t)) {
    if (std::isnan(t)) return 0.0;
    return t < 0.0 ? 0.0 : 1.0;
  }
  double x = std::clamp(t, 0.0, 1.0);
  return x * x * (3.0 - 2.0 * x);
}

NormalizedRect ComputeClampedCropRect(double scale, double focus_x,
                                      double focus_y) {
  if (!std::isfinite(scale) || scale <= 1.0001) {
    return NormalizedRect{0.0, 0.0, 1.0, 1.0};
  }
  double safe_fx = std::isfinite(focus_x) ? std::clamp(focus_x, 0.0, 1.0) : 0.5;
  double safe_fy = std::isfinite(focus_y) ? std::clamp(focus_y, 0.0, 1.0) : 0.5;
  double crop_w = std::clamp(1.0 / scale, 0.05, 1.0);
  double crop_h = crop_w;
  double left = std::clamp(safe_fx - crop_w * 0.5, 0.0, 1.0 - crop_w);
  double top = std::clamp(safe_fy - crop_h * 0.5, 0.0, 1.0 - crop_h);
  return NormalizedRect{left, top, crop_w, crop_h};
}

std::pair<double, double> EvaluateFocusForSegment(
    const StudioZoomSegment& seg,
    const std::vector<StudioClickEvent>& click_events, int64_t position_ms) {
  if (!seg.is_auto_generated || click_events.empty()) {
    return {seg.focus_x, seg.focus_y};
  }

  std::vector<const StudioClickEvent*> seg_clicks;
  for (const auto& click : click_events) {
    if (click.timestamp_ms >= seg.start_ms && click.timestamp_ms <= seg.end_ms) {
      seg_clicks.push_back(&click);
    }
  }
  if (seg_clicks.size() <= 1) {
    return {seg.focus_x, seg.focus_y};
  }

  std::sort(seg_clicks.begin(), seg_clicks.end(),
            [](const StudioClickEvent* a, const StudioClickEvent* b) {
              return a->timestamp_ms < b->timestamp_ms;
            });

  double fx = seg_clicks[0]->x;
  double fy = seg_clicks[0]->y;
  for (size_t i = 1; i < seg_clicks.size(); ++i) {
    const StudioClickEvent* click = seg_clicks[i];
    if (position_ms < click->timestamp_ms) {
      break;
    }
    if (static_cast<double>(position_ms) >=
        static_cast<double>(click->timestamp_ms) + kPanDurationMs) {
      fx = click->x;
      fy = click->y;
    } else {
      double t = Smoothstep(static_cast<double>(position_ms - click->timestamp_ms) /
                            kPanDurationMs);
      fx += (click->x - fx) * t;
      fy += (click->y - fy) * t;
    }
  }
  return {fx, fy};
}

// Gene - Dec, 26, 2026: return zoom_scale alongside crop rect so webcam shrinkDuringZoom animates in lockstep
// NormalizedRect EvaluateNormalizedCropRect(const StudioExportRecipe& recipe,
//                                           int64_t position_ms) {
//   if (!recipe.zoom_enabled || recipe.zoom_segments.empty()) {
//     return NormalizedRect{0.0, 0.0, 1.0, 1.0};
//   }
//
//   const StudioZoomSegment* active = nullptr;
//   for (const auto& seg : recipe.zoom_segments) {
//     if (position_ms >= seg.start_ms && position_ms <= seg.end_ms) {
//       active = &seg;
//       break;
//     }
//   }
//   if (!active || active->end_ms <= active->start_ms) {
//     return NormalizedRect{0.0, 0.0, 1.0, 1.0};
//   }
//
//   double seg_dur = static_cast<double>(active->end_ms - active->start_ms);
//   double half = seg_dur * 0.5;
//   double e_in = (std::min)(kEaseInMs, half);
//   double e_out = (std::min)(kEaseOutMs, half);
//
//   double factor = 1.0;
//   double pos_d = static_cast<double>(position_ms);
//   double start_d = static_cast<double>(active->start_ms);
//   double end_d = static_cast<double>(active->end_ms);
//
//   if (e_in > 0.0 && pos_d < start_d + e_in) {
//     factor = Smoothstep((pos_d - start_d) / e_in);
//   } else if (e_out > 0.0 && pos_d > end_d - e_out) {
//     factor = Smoothstep((end_d - pos_d) / e_out);
//   }
//
//   double scale = 1.0 + (active->zoom_scale - 1.0) * factor;
//   auto focus = EvaluateFocusForSegment(*active, recipe.click_events, position_ms);
//   return ComputeClampedCropRect(scale, focus.first, focus.second);
// }
std::pair<double, NormalizedRect> EvaluateZoomAndCropRect(
    const StudioExportRecipe& recipe, int64_t position_ms) {
  if (!recipe.zoom_enabled || recipe.zoom_segments.empty()) {
    return {1.0, NormalizedRect{0.0, 0.0, 1.0, 1.0}};
  }

  const StudioZoomSegment* active = nullptr;
  for (const auto& seg : recipe.zoom_segments) {
    if (position_ms >= seg.start_ms && position_ms <= seg.end_ms) {
      active = &seg;
      break;
    }
  }
  if (!active || active->end_ms <= active->start_ms) {
    return {1.0, NormalizedRect{0.0, 0.0, 1.0, 1.0}};
  }

  double seg_dur = static_cast<double>(active->end_ms - active->start_ms);
  double half = seg_dur * 0.5;
  double e_in = (std::min)(kEaseInMs, half);
  double e_out = (std::min)(kEaseOutMs, half);

  double factor = 1.0;
  double pos_d = static_cast<double>(position_ms);
  double start_d = static_cast<double>(active->start_ms);
  double end_d = static_cast<double>(active->end_ms);

  if (e_in > 0.0 && pos_d < start_d + e_in) {
    factor = Smoothstep((pos_d - start_d) / e_in);
  } else if (e_out > 0.0 && pos_d > end_d - e_out) {
    factor = Smoothstep((end_d - pos_d) / e_out);
  }

  double scale = 1.0 + (active->zoom_scale - 1.0) * factor;
  auto focus = EvaluateFocusForSegment(*active, recipe.click_events, position_ms);
  return {scale, ComputeClampedCropRect(scale, focus.first, focus.second)};
}

struct WebcamBubbleLayout {
  double x = 0.0;
  double y = 0.0;
  double width = 0.0;
  double height = 0.0;
  double corner_radius = 0.0;
};

WebcamBubbleLayout ComputeWebcamBubble(const StudioVideoRect& video_rect,
                                       const StudioWebcamConfig& cfg,
                                       double zoom_scale) {
  const double vw =
      (!std::isfinite(video_rect.width) || video_rect.width <= 0.0)
          ? 1.0
          : video_rect.width;
  const double vh =
      (!std::isfinite(video_rect.height) || video_rect.height <= 0.0)
          ? 1.0
          : video_rect.height;

  double shrink = 1.0;
  if (cfg.shrink_during_zoom && std::isfinite(zoom_scale) && zoom_scale > 1.0) {
    const double t = std::clamp((zoom_scale - 1.0) / 0.35, 0.0, 1.0);
    shrink = 1.0 - 0.30 * Smoothstep(t);
  }

  const double max_h = (std::max)(1.0, vh * 0.6);
  const double min_h = (std::min)(24.0, max_h);
  const double h = std::clamp(vh * cfg.size_ratio * shrink, min_h, max_h);

  double w = 0.0;
  if (cfg.shape == "roundedRect") {
    w = std::clamp(h * (16.0 / 9.0), min_h, (std::max)(min_h, vw * 0.42));
  } else {
    w = (std::min)(h, vw * 0.6);
  }

  const double radius = (cfg.shape == "circle")
                            ? ((std::min)(w, h) / 2.0)
                            : ((std::min)(w, h) * 0.16);
  const double m = (std::min)(vw, vh) * cfg.margin_ratio;

  const double max_left = (std::max)(0.0, vw - w);
  const double max_top = (std::max)(0.0, vh - h);

  double left = 0.0;
  double top = 0.0;
  if (cfg.corner == "bottomRight") {
    left = std::clamp(vw - w - m, 0.0, max_left);
    top = std::clamp(vh - h - m, 0.0, max_top);
  } else if (cfg.corner == "topLeft") {
    left = std::clamp(m, 0.0, max_left);
    top = std::clamp(m, 0.0, max_top);
  } else if (cfg.corner == "topRight") {
    left = std::clamp(vw - w - m, 0.0, max_left);
    top = std::clamp(m, 0.0, max_top);
  } else {
    left = std::clamp(m, 0.0, max_left);
    top = std::clamp(vh - h - m, 0.0, max_top);
  }

  return WebcamBubbleLayout{video_rect.x + left, video_rect.y + top, w, h,
                            radius};
}

std::vector<ActiveKeystrokeBadge> EvaluateActiveKeystrokes(
    const StudioExportRecipe& recipe,
    const std::vector<const StudioKeystrokeEvent*>& sorted_keys,
    int64_t position_ms) {
  std::vector<ActiveKeystrokeBadge> result;
  if (!recipe.keystrokes_enabled || sorted_keys.empty()) {
    return result;
  }

  std::vector<const StudioKeystrokeEvent*> matching;
  for (const StudioKeystrokeEvent* ev : sorted_keys) {
    int64_t elapsed = position_ms - ev->timestamp_ms;
    if (elapsed >= 0 && elapsed <= kKeystrokeHoldMs) {
      matching.push_back(ev);
    }
  }
  if (matching.empty()) {
    return result;
  }

  size_t start_idx = matching.size() > 2 ? matching.size() - 2 : 0;
  double half_hold = static_cast<double>(kKeystrokeHoldMs) * 0.5;
  double fade_in = (std::min)(kKeystrokeFadeInMs, half_hold);
  double fade_out = (std::min)(kKeystrokeFadeOutMs, half_hold);

  for (size_t i = start_idx; i < matching.size(); ++i) {
    const StudioKeystrokeEvent* ev = matching[i];
    double elapsed = static_cast<double>(position_ms - ev->timestamp_ms);
    double opacity = 1.0;
    if (fade_in > 0.0 && elapsed < fade_in) {
      opacity = std::clamp(elapsed / fade_in, 0.0, 1.0);
    } else if (fade_out > 0.0 &&
               elapsed > static_cast<double>(kKeystrokeHoldMs) - fade_out) {
      opacity = std::clamp(
          (static_cast<double>(kKeystrokeHoldMs) - elapsed) / fade_out, 0.0,
          1.0);
    }
    result.push_back(ActiveKeystrokeBadge{ev, opacity});
  }
  return result;
}

bool DecodeBackdropBgra(const std::vector<uint8_t>& png_bytes, int out_w,
                        int out_h, bool is_dark,
                        std::vector<uint8_t>* out_bgra) {
  if (!out_bgra || out_w <= 0 || out_h <= 0) return false;
  const size_t pixel_count =
      static_cast<size_t>(out_w) * static_cast<size_t>(out_h);
  out_bgra->resize(pixel_count * 4);

  auto fill_fallback = [&]() {
    const uint8_t b = is_dark ? 0x16 : 0xF4;
    const uint8_t g = is_dark ? 0x14 : 0xF4;
    const uint8_t r = is_dark ? 0x14 : 0xF6;
    for (size_t i = 0; i < pixel_count; ++i) {
      (*out_bgra)[i * 4 + 0] = b;
      (*out_bgra)[i * 4 + 1] = g;
      (*out_bgra)[i * 4 + 2] = r;
      (*out_bgra)[i * 4 + 3] = 0xFF;
    }
  };

  if (png_bytes.empty()) {
    fill_fallback();
    return true;
  }

  ComPtr<IWICImagingFactory> factory;
  if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&factory))) ||
      !factory) {
    fill_fallback();
    return false;
  }

  ComPtr<IWICStream> stream;
  if (FAILED(factory->CreateStream(&stream)) || !stream) {
    fill_fallback();
    return false;
  }

  if (FAILED(stream->InitializeFromMemory(
          const_cast<BYTE*>(png_bytes.data()),
          static_cast<DWORD>(png_bytes.size())))) {
    fill_fallback();
    return false;
  }

  ComPtr<IWICBitmapDecoder> decoder;
  if (FAILED(factory->CreateDecoderFromStream(
          stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad, &decoder)) ||
      !decoder) {
    fill_fallback();
    return false;
  }

  ComPtr<IWICBitmapFrameDecode> frame;
  if (FAILED(decoder->GetFrame(0, &frame)) || !frame) {
    fill_fallback();
    return false;
  }

  UINT src_w = 0;
  UINT src_h = 0;
  if (FAILED(frame->GetSize(&src_w, &src_h)) || src_w == 0 || src_h == 0) {
    fill_fallback();
    return false;
  }

  ComPtr<IWICBitmapSource> source = frame;
  if (static_cast<int>(src_w) != out_w || static_cast<int>(src_h) != out_h) {
    ComPtr<IWICBitmapScaler> scaler;
    if (SUCCEEDED(factory->CreateBitmapScaler(&scaler)) && scaler &&
        SUCCEEDED(scaler->Initialize(source.Get(), static_cast<UINT>(out_w),
                                     static_cast<UINT>(out_h),
                                     WICBitmapInterpolationModeFant))) {
      source = scaler;
    }
  }

  ComPtr<IWICFormatConverter> converter;
  if (FAILED(factory->CreateFormatConverter(&converter)) || !converter) {
    fill_fallback();
    return false;
  }

  if (FAILED(converter->Initialize(source.Get(), GUID_WICPixelFormat32bppBGRA,
                                   WICBitmapDitherTypeNone, nullptr, 0.0,
                                   WICBitmapPaletteTypeCustom))) {
    fill_fallback();
    return false;
  }

  const UINT stride = static_cast<UINT>(out_w) * 4U;
  if (FAILED(converter->CopyPixels(
          nullptr, stride, static_cast<UINT>(out_bgra->size()),
          out_bgra->data()))) {
    fill_fallback();
    return false;
  }

  for (size_t i = 0; i < pixel_count; ++i) {
    (*out_bgra)[i * 4 + 3] = 0xFF;
  }
  return true;
}

struct DibSectionBuffer {
  HDC dc = nullptr;
  HBITMAP bmp = nullptr;
  HGDIOBJ old_bmp = nullptr;
  uint8_t* bits = nullptr;
  int width = 0;
  int height = 0;

  ~DibSectionBuffer() { Release(); }

  void Release() {
    if (dc && old_bmp) {
      ::SelectObject(dc, old_bmp);
      old_bmp = nullptr;
    }
    if (bmp) {
      ::DeleteObject(bmp);
      bmp = nullptr;
    }
    if (dc) {
      ::DeleteDC(dc);
      dc = nullptr;
    }
    bits = nullptr;
    width = 0;
    height = 0;
  }

  bool EnsureSize(int w, int h) {
    if (w <= 0 || h <= 0) return false;
    if (dc && bmp && width >= w && height >= h) {
      return true;
    }
    Release();

    HDC screen_dc = ::GetDC(nullptr);
    if (!screen_dc) return false;
    dc = ::CreateCompatibleDC(screen_dc);
    ::ReleaseDC(nullptr, screen_dc);
    if (!dc) return false;

    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = w;
    bmi.bmiHeader.biHeight = -h;  // Top-down DIB.
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* raw_bits = nullptr;
    bmp = ::CreateDIBSection(dc, &bmi, DIB_RGB_COLORS, &raw_bits, nullptr, 0);
    if (!bmp || !raw_bits) {
      Release();
      return false;
    }
    old_bmp = ::SelectObject(dc, bmp);
    bits = static_cast<uint8_t*>(raw_bits);
    width = w;
    height = h;
    return true;
  }
};

class StudioCompositor {
 public:
  bool Initialize(const StudioExportRecipe& recipe, int out_w, int out_h,
                  const StudioVideoRect& scaled_rect) {
    out_w_ = out_w;
    out_h_ = out_h;
    is_dark_ = recipe.is_dark;
    keystroke_pos_ = recipe.keystroke_position;

    if (scaled_rect.width > 1.0 && scaled_rect.height > 1.0) {
      video_rect_ = scaled_rect;
    } else {
      video_rect_ = StudioVideoRect{0.0, 0.0, static_cast<double>(out_w),
                                    static_cast<double>(out_h), 0.0};
    }

    DecodeBackdropBgra(recipe.backdrop_png_bytes, out_w_, out_h_,
                       recipe.is_dark, &backdrop_bgra_);
    work_bgra_.resize(backdrop_bgra_.size());

    // Pre-compute anti-aliased rounded-corner alpha mask once for video_rect.
    ix0_ = (std::max)(0, static_cast<int>(std::floor(video_rect_.x)));
    iy0_ = (std::max)(0, static_cast<int>(std::floor(video_rect_.y)));
    ix1_ = (std::min)(
        out_w_,
        static_cast<int>(std::ceil(video_rect_.x + video_rect_.width)));
    iy1_ = (std::min)(
        out_h_,
        static_cast<int>(std::ceil(video_rect_.y + video_rect_.height)));
    mask_w_ = (std::max)(0, ix1_ - ix0_);
    mask_h_ = (std::max)(0, iy1_ - iy0_);

    corner_alpha_.assign(
        static_cast<size_t>(mask_w_) * static_cast<size_t>(mask_h_), 0);
    sx_floor_.resize(static_cast<size_t>(mask_w_));
    sx_ceil_.resize(static_cast<size_t>(mask_w_));
    fx_weight_.resize(static_cast<size_t>(mask_w_));

    if (mask_w_ > 0 && mask_h_ > 0) {
      double r = std::clamp(
          video_rect_.corner_radius, 0.0,
          0.5 * (std::min)(video_rect_.width, video_rect_.height));
      double mx = video_rect_.x + video_rect_.width * 0.5;
      double my = video_rect_.y + video_rect_.height * 0.5;
      double hx = video_rect_.width * 0.5 - r;
      double hy = video_rect_.height * 0.5 - r;

      for (int py = iy0_; py < iy1_; ++py) {
        double cy = static_cast<double>(py) + 0.5;
        double dy = std::abs(cy - my) - hy;
        uint8_t* mask_row =
            corner_alpha_.data() +
            static_cast<size_t>(py - iy0_) * static_cast<size_t>(mask_w_);
        for (int px = ix0_; px < ix1_; ++px) {
          double cx = static_cast<double>(px) + 0.5;
          double dx = std::abs(cx - mx) - hx;
          double out_dist = std::hypot((std::max)(dx, 0.0), (std::max)(dy, 0.0));
          double in_dist = (std::min)((std::max)(dx, dy), 0.0);
          double sdf = out_dist + in_dist - r;
          double cov = std::clamp(0.5 - sdf, 0.0, 1.0);
          mask_row[px - ix0_] = static_cast<uint8_t>(std::lround(cov * 255.0));
        }
      }
    }

    // Sort keystrokes once and create reusable GDI font when enabled.
    if (recipe.keystrokes_enabled && !recipe.keystroke_events.empty()) {
      for (const auto& ev : recipe.keystroke_events) {
        if (!ev.keys.empty() || !ev.display_label.empty()) {
          sorted_keys_.push_back(&ev);
        }
      }
      std::sort(sorted_keys_.begin(), sorted_keys_.end(),
                [](const StudioKeystrokeEvent* a, const StudioKeystrokeEvent* b) {
                  return a->timestamp_ms < b->timestamp_ms;
                });
      if (!sorted_keys_.empty()) {
        double ui_scale =
            std::clamp(video_rect_.height / 720.0, 0.55, 1.85);
        int font_px = (std::max)(10, static_cast<int>(std::lround(15.0 * ui_scale)));
        key_font_ = ::CreateFontW(
            -font_px, 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
            DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
            ANTIALIASED_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
      }
    }

    return true;
  }

  ~StudioCompositor() {
    if (key_font_) {
      ::DeleteObject(key_font_);
      key_font_ = nullptr;
    }
  }

  // Gene - Dec, 26, 2026: extend Composite to draw optional webcam PiP bubble before keystroke pills
  // const std::vector<uint8_t>& Composite(const uint8_t* src_data, int src_w,
  //                                       int src_h, int32_t src_stride,
  //                                       const StudioExportRecipe& recipe,
  //                                       int64_t source_ms) {
  //   std::memcpy(work_bgra_.data(), backdrop_bgra_.data(), backdrop_bgra_.size());
  //
  //   if (src_data && src_w > 0 && src_h > 0 && mask_w_ > 0 && mask_h_ > 0) {
  //     NormalizedRect crop = EvaluateNormalizedCropRect(recipe, source_ms);
  const std::vector<uint8_t>& Composite(const uint8_t* src_data, int src_w,
                                        int src_h, int32_t src_stride,
                                        const StudioExportRecipe& recipe,
                                        int64_t source_ms,
                                        const uint8_t* cam_bgra = nullptr,
                                        int cam_w = 0, int cam_h = 0,
                                        int32_t cam_stride = 0) {
    std::memcpy(work_bgra_.data(), backdrop_bgra_.data(), backdrop_bgra_.size());

    double zoom_scale = 1.0;
    if (src_data && src_w > 0 && src_h > 0 && mask_w_ > 0 && mask_h_ > 0) {
      auto zoom_and_crop = EvaluateZoomAndCropRect(recipe, source_ms);
      zoom_scale = zoom_and_crop.first;
      const NormalizedRect& crop = zoom_and_crop.second;
      UINT32 abs_stride = static_cast<UINT32>(
          src_stride >= 0 ? src_stride : -src_stride);

      for (int dx_i = 0; dx_i < mask_w_; ++dx_i) {
        int px = ix0_ + dx_i;
        double u = std::clamp(
            (static_cast<double>(px) + 0.5 - video_rect_.x) / video_rect_.width,
            0.0, 1.0);
        double sx = (crop.left + u * crop.width) * static_cast<double>(src_w) -
                    0.5;
        sx = std::clamp(sx, 0.0, static_cast<double>(src_w - 1));
        int x0 = static_cast<int>(sx);
        int x1 = (std::min)(x0 + 1, src_w - 1);
        sx_floor_[static_cast<size_t>(dx_i)] = x0;
        sx_ceil_[static_cast<size_t>(dx_i)] = x1;
        fx_weight_[static_cast<size_t>(dx_i)] =
            static_cast<int>(std::lround((sx - static_cast<double>(x0)) * 256.0));
      }

      const size_t dst_stride = static_cast<size_t>(out_w_) * 4U;
      for (int dy_i = 0; dy_i < mask_h_; ++dy_i) {
        int py = iy0_ + dy_i;
        double v = std::clamp(
            (static_cast<double>(py) + 0.5 - video_rect_.y) / video_rect_.height,
            0.0, 1.0);
        double sy =
            (crop.top + v * crop.height) * static_cast<double>(src_h) - 0.5;
        sy = std::clamp(sy, 0.0, static_cast<double>(src_h - 1));
        int y0 = static_cast<int>(sy);
        int y1 = (std::min)(y0 + 1, src_h - 1);
        int fy =
            static_cast<int>(std::lround((sy - static_cast<double>(y0)) * 256.0));
        int inv_fy = 256 - fy;

        int mem_y0 = (src_stride >= 0) ? y0 : (src_h - 1 - y0);
        int mem_y1 = (src_stride >= 0) ? y1 : (src_h - 1 - y1);
        const uint8_t* row0 =
            src_data + static_cast<size_t>(mem_y0) * abs_stride;
        const uint8_t* row1 =
            src_data + static_cast<size_t>(mem_y1) * abs_stride;

        const uint8_t* mask_row =
            corner_alpha_.data() +
            static_cast<size_t>(dy_i) * static_cast<size_t>(mask_w_);
        uint8_t* dst_row =
            work_bgra_.data() + static_cast<size_t>(py) * dst_stride +
            static_cast<size_t>(ix0_) * 4U;

        for (int dx_i = 0; dx_i < mask_w_; ++dx_i) {
          uint8_t alpha = mask_row[dx_i];
          if (alpha == 0) continue;

          int x0 = sx_floor_[static_cast<size_t>(dx_i)];
          int x1 = sx_ceil_[static_cast<size_t>(dx_i)];
          int fx = fx_weight_[static_cast<size_t>(dx_i)];
          int inv_fx = 256 - fx;

          const uint8_t* p00 = row0 + static_cast<size_t>(x0) * 4U;
          const uint8_t* p10 = row0 + static_cast<size_t>(x1) * 4U;
          const uint8_t* p01 = row1 + static_cast<size_t>(x0) * 4U;
          const uint8_t* p11 = row1 + static_cast<size_t>(x1) * 4U;

          int w00 = inv_fx * inv_fy;
          int w10 = fx * inv_fy;
          int w01 = inv_fx * fy;
          int w11 = fx * fy;

          int sb = (p00[0] * w00 + p10[0] * w10 + p01[0] * w01 + p11[0] * w11 +
                    32768) >>
                   16;
          int sg = (p00[1] * w00 + p10[1] * w10 + p01[1] * w01 + p11[1] * w11 +
                    32768) >>
                   16;
          int sr = (p00[2] * w00 + p10[2] * w10 + p01[2] * w01 + p11[2] * w11 +
                    32768) >>
                   16;

          uint8_t* dst = dst_row + static_cast<size_t>(dx_i) * 4U;
          if (alpha == 255) {
            dst[0] = static_cast<uint8_t>(sb);
            dst[1] = static_cast<uint8_t>(sg);
            dst[2] = static_cast<uint8_t>(sr);
            dst[3] = 0xFF;
          } else {
            int inv_a = 255 - static_cast<int>(alpha);
            dst[0] = static_cast<uint8_t>(
                (sb * alpha + static_cast<int>(dst[0]) * inv_a + 127) / 255);
            dst[1] = static_cast<uint8_t>(
                (sg * alpha + static_cast<int>(dst[1]) * inv_a + 127) / 255);
            dst[2] = static_cast<uint8_t>(
                (sr * alpha + static_cast<int>(dst[2]) * inv_a + 127) / 255);
            dst[3] = 0xFF;
          }
        }
      }
    }

    if (cam_bgra && cam_w > 0 && cam_h > 0 && recipe.webcam.enabled &&
        mask_w_ > 0 && mask_h_ > 0) {
      DrawWebcamBubble(cam_bgra, cam_w, cam_h, cam_stride, recipe.webcam,
                       zoom_scale);
    }

    if (!sorted_keys_.empty() && key_font_) {
      auto badges = EvaluateActiveKeystrokes(recipe, sorted_keys_, source_ms);
      if (!badges.empty()) {
        DrawKeystrokeBadges(badges);
      }
    }

    return work_bgra_;
  }

 private:
  void DrawWebcamBubble(const uint8_t* cam_bgra, int cam_w, int cam_h,
                        int32_t cam_stride, const StudioWebcamConfig& cfg,
                        double zoom_scale) {
    WebcamBubbleLayout bubble =
        ComputeWebcamBubble(video_rect_, cfg, zoom_scale);
    if (bubble.width < 2.0 || bubble.height < 2.0) return;

    const UINT32 cam_abs_stride = static_cast<UINT32>(
        cam_stride >= 0 ? cam_stride : -cam_stride);
    if (cam_abs_stride < static_cast<UINT32>(cam_w) * 4U) return;

    const double r = std::clamp(
        bubble.corner_radius, 0.0,
        0.5 * (std::min)(bubble.width, bubble.height));
    const double mx = bubble.x + bubble.width * 0.5;
    const double my = bubble.y + bubble.height * 0.5;
    const double hx = bubble.width * 0.5 - r;
    const double hy = bubble.height * 0.5 - r;

    const double shadow_dy = (std::max)(2.0, bubble.height * 0.03);
    const double shadow_blur = (std::max)(4.0, bubble.height * 0.09);
    const int bx0 =
        (std::max)(ix0_, static_cast<int>(std::floor(bubble.x - shadow_blur)));
    const int by0 =
        (std::max)(iy0_, static_cast<int>(std::floor(bubble.y - shadow_blur)));
    const int bx1 = (std::min)(
        ix1_,
        static_cast<int>(std::ceil(bubble.x + bubble.width + shadow_blur)));
    const int by1 = (std::min)(
        iy1_, static_cast<int>(
                  std::ceil(bubble.y + bubble.height + shadow_dy + shadow_blur)));
    if (bx1 <= bx0 || by1 <= by0) return;

    // Aspect-fill crop rectangle inside source webcam frame.
    const double target_aspect = bubble.width / (std::max)(1.0, bubble.height);
    const double img_aspect =
        static_cast<double>(cam_w) / static_cast<double>(cam_h);
    double crop_x = 0.0;
    double crop_y = 0.0;
    double crop_w = static_cast<double>(cam_w);
    double crop_h = static_cast<double>(cam_h);
    if (img_aspect > target_aspect) {
      crop_w = (std::max)(1.0, crop_h * target_aspect);
      crop_x = (static_cast<double>(cam_w) - crop_w) * 0.5;
    } else {
      crop_h = (std::max)(1.0, crop_w / (std::max)(0.001, target_aspect));
      crop_y = (static_cast<double>(cam_h) - crop_h) * 0.5;
    }

    const size_t dst_stride = static_cast<size_t>(out_w_) * 4U;
    for (int py = by0; py < by1; ++py) {
      const double cy = static_cast<double>(py) + 0.5;
      const double dy = std::abs(cy - my) - hy;
      const double s_dy = std::abs((cy - shadow_dy) - my) - hy;

      const uint8_t* video_mask_row =
          corner_alpha_.data() +
          static_cast<size_t>(py - iy0_) * static_cast<size_t>(mask_w_);
      uint8_t* dst_row =
          work_bgra_.data() + static_cast<size_t>(py) * dst_stride;

      const double v =
          std::clamp((cy - bubble.y) / bubble.height, 0.0, 1.0);
      double sy = crop_y + v * crop_h - 0.5;
      sy = std::clamp(sy, 0.0, static_cast<double>(cam_h - 1));
      const int y0 = static_cast<int>(sy);
      const int y1 = (std::min)(y0 + 1, cam_h - 1);
      const int fy =
          static_cast<int>(std::lround((sy - static_cast<double>(y0)) * 256.0));
      const int inv_fy = 256 - fy;

      const int mem_y0 = (cam_stride >= 0) ? y0 : (cam_h - 1 - y0);
      const int mem_y1 = (cam_stride >= 0) ? y1 : (cam_h - 1 - y1);
      const uint8_t* cam_row0 =
          cam_bgra + static_cast<size_t>(mem_y0) * cam_abs_stride;
      const uint8_t* cam_row1 =
          cam_bgra + static_cast<size_t>(mem_y1) * cam_abs_stride;

      for (int px = bx0; px < bx1; ++px) {
        const uint8_t video_alpha = video_mask_row[px - ix0_];
        if (video_alpha == 0) continue;
        const double clip_cov = static_cast<double>(video_alpha) / 255.0;

        const double cx = static_cast<double>(px) + 0.5;
        const double dx = std::abs(cx - mx) - hx;
        const double out_dist =
            std::hypot((std::max)(dx, 0.0), (std::max)(dy, 0.0));
        const double in_dist = (std::min)((std::max)(dx, dy), 0.0);
        const double sdf = out_dist + in_dist - r;

        uint8_t* dst = dst_row + static_cast<size_t>(px) * 4U;
        double out_b = static_cast<double>(dst[0]);
        double out_g = static_cast<double>(dst[1]);
        double out_r = static_cast<double>(dst[2]);

        const double fill_cov = std::clamp(0.5 - sdf, 0.0, 1.0);
        if (fill_cov < 1.0) {
          const double s_out =
              std::hypot((std::max)(dx, 0.0), (std::max)(s_dy, 0.0));
          const double s_in = (std::min)((std::max)(dx, s_dy), 0.0);
          const double shadow_sdf = s_out + s_in - r;
          if (shadow_sdf < shadow_blur) {
            const double sc =
                std::clamp((shadow_blur - shadow_sdf) / shadow_blur, 0.0, 1.0);
            const double shadow_a = 0.28 * sc * sc * clip_cov;
            out_b *= (1.0 - shadow_a);
            out_g *= (1.0 - shadow_a);
            out_r *= (1.0 - shadow_a);
          }
        }

        if (fill_cov > 0.0) {
          double u = std::clamp((cx - bubble.x) / bubble.width, 0.0, 1.0);
          if (cfg.mirrored) {
            u = 1.0 - u;
          }
          double sx = crop_x + u * crop_w - 0.5;
          sx = std::clamp(sx, 0.0, static_cast<double>(cam_w - 1));
          const int x0 = static_cast<int>(sx);
          const int x1 = (std::min)(x0 + 1, cam_w - 1);
          const int fx = static_cast<int>(
              std::lround((sx - static_cast<double>(x0)) * 256.0));
          const int inv_fx = 256 - fx;

          const uint8_t* p00 = cam_row0 + static_cast<size_t>(x0) * 4U;
          const uint8_t* p10 = cam_row0 + static_cast<size_t>(x1) * 4U;
          const uint8_t* p01 = cam_row1 + static_cast<size_t>(x0) * 4U;
          const uint8_t* p11 = cam_row1 + static_cast<size_t>(x1) * 4U;

          const int w00 = inv_fx * inv_fy;
          const int w10 = fx * inv_fy;
          const int w01 = inv_fx * fy;
          const int w11 = fx * fy;

          const double cb = static_cast<double>(
              (p00[0] * w00 + p10[0] * w10 + p01[0] * w01 + p11[0] * w11 +
               32768) >>
              16);
          const double cg = static_cast<double>(
              (p00[1] * w00 + p10[1] * w10 + p01[1] * w01 + p11[1] * w11 +
               32768) >>
              16);
          const double cr = static_cast<double>(
              (p00[2] * w00 + p10[2] * w10 + p01[2] * w01 + p11[2] * w11 +
               32768) >>
              16);

          const double fa = fill_cov * clip_cov;
          out_b = cb * fa + out_b * (1.0 - fa);
          out_g = cg * fa + out_g * (1.0 - fa);
          out_r = cr * fa + out_r * (1.0 - fa);
        }

        if (cfg.show_border) {
          const double rim_cov = std::clamp(0.5 - sdf, 0.0, 1.0) *
                                 std::clamp(sdf + 2.5, 0.0, 1.0);
          if (rim_cov > 0.0) {
            const double ra = 0.85 * rim_cov * clip_cov;
            out_b = 245.0 * ra + out_b * (1.0 - ra);
            out_g = 245.0 * ra + out_g * (1.0 - ra);
            out_r = 245.0 * ra + out_r * (1.0 - ra);
          }
        }

        dst[0] = static_cast<uint8_t>(std::clamp(std::lround(out_b), 0L, 255L));
        dst[1] = static_cast<uint8_t>(std::clamp(std::lround(out_g), 0L, 255L));
        dst[2] = static_cast<uint8_t>(std::clamp(std::lround(out_r), 0L, 255L));
        dst[3] = 0xFF;
      }
    }
  }
  void DrawKeystrokeBadges(const std::vector<ActiveKeystrokeBadge>& badges) {
    double ui_scale = std::clamp(video_rect_.height / 720.0, 0.55, 1.85);
    int chip_h =
        (std::max)(16, static_cast<int>(std::lround(30.0 * ui_scale)));
    int min_chip_w =
        (std::max)(16, static_cast<int>(std::lround(28.0 * ui_scale)));
    int chip_pad_h =
        (std::max)(4, static_cast<int>(std::lround(9.0 * ui_scale)));
    int chip_gap =
        (std::max)(2, static_cast<int>(std::lround(5.0 * ui_scale)));
    double chip_radius = (std::max)(2.0, 7.0 * ui_scale);
    int row_gap =
        (std::max)(3, static_cast<int>(std::lround(7.0 * ui_scale)));
    int margin_bottom = (std::max)(
        12, static_cast<int>(std::lround(video_rect_.height * 0.045)));
    int margin_side = (std::max)(
        12, static_cast<int>(std::lround(video_rect_.width * 0.035)));

    const uint8_t surf_b = is_dark_ ? 28 : 253;
    const uint8_t surf_g = is_dark_ ? 24 : 251;
    const uint8_t surf_r = is_dark_ ? 24 : 251;
    const double surf_alpha = is_dark_ ? 0.88 : 0.92;

    const uint8_t border_b = is_dark_ ? 255 : 28;
    const uint8_t border_g = is_dark_ ? 255 : 24;
    const uint8_t border_r = is_dark_ ? 255 : 24;
    const double border_alpha = is_dark_ ? 0.22 : 0.18;

    const uint8_t ink_b = is_dark_ ? 250 : 23;
    const uint8_t ink_g = is_dark_ ? 250 : 23;
    const uint8_t ink_r = is_dark_ ? 250 : 23;

    // Newest badge sits at bottom (row_idx = 0), older badge stacks above it.
    int row_count = static_cast<int>(badges.size());
    for (int row_idx = 0; row_idx < row_count; ++row_idx) {
      const ActiveKeystrokeBadge& badge =
          badges[static_cast<size_t>(row_count - 1 - row_idx)];
      if (badge.opacity <= 0.01) continue;

      std::vector<std::wstring> labels;
      if (!badge.event->keys.empty()) {
        for (const auto& k : badge.event->keys) {
          std::wstring wk = Utf8ToWideLocal(k);
          if (!wk.empty()) labels.push_back(std::move(wk));
        }
      } else if (!badge.event->display_label.empty()) {
        std::wstring wk = Utf8ToWideLocal(badge.event->display_label);
        if (!wk.empty()) labels.push_back(std::move(wk));
      }
      if (labels.empty()) continue;

      if (!text_dib_.EnsureSize(out_w_, chip_h)) continue;
      HGDIOBJ old_font = ::SelectObject(text_dib_.dc, key_font_);

      struct MeasuredChip {
        std::wstring text;
        int width = 0;
      };
      std::vector<MeasuredChip> chips;
      int total_row_w = 0;
      for (size_t i = 0; i < labels.size(); ++i) {
        RECT calc = {0, 0, 0, chip_h};
        ::DrawTextW(text_dib_.dc, labels[i].c_str(),
                    static_cast<int>(labels[i].size()), &calc,
                    DT_CALCRECT | DT_SINGLELINE | DT_NOPREFIX);
        int text_w = static_cast<int>(calc.right - calc.left);
        int cw = (std::max)(min_chip_w, text_w + chip_pad_h * 2);
        chips.push_back(MeasuredChip{labels[i], cw});
        total_row_w += cw;
        if (i > 0) total_row_w += chip_gap;
      }
      ::SelectObject(text_dib_.dc, old_font);

      int row_x = 0;
      if (keystroke_pos_ == "bottomLeft") {
        row_x = static_cast<int>(std::lround(video_rect_.x)) + margin_side;
      } else if (keystroke_pos_ == "bottomRight") {
        row_x = static_cast<int>(
                    std::lround(video_rect_.x + video_rect_.width)) -
                margin_side - total_row_w;
      } else {
        row_x = static_cast<int>(
                    std::lround(video_rect_.x + video_rect_.width * 0.5)) -
                total_row_w / 2;
      }
      int row_y = static_cast<int>(
                      std::lround(video_rect_.y + video_rect_.height)) -
                  margin_bottom - chip_h - row_idx * (chip_h + row_gap);

      int clip_x0 = (std::max)(0, row_x);
      int clip_y0 = (std::max)(0, row_y);
      int clip_x1 = (std::min)(out_w_, row_x + total_row_w);
      int clip_y1 = (std::min)(out_h_, row_y + chip_h);
      if (clip_x1 <= clip_x0 || clip_y1 <= clip_y0) continue;

      if (!pill_dib_.EnsureSize(total_row_w, chip_h) ||
          !dst_dib_.EnsureSize(total_row_w, chip_h)) {
        continue;
      }

      // Clear pill DIB to transparent premultiplied BGRA.
      for (int py = 0; py < chip_h; ++py) {
        std::memset(
            pill_dib_.bits +
                static_cast<size_t>(py) * static_cast<size_t>(pill_dib_.width) *
                    4U,
            0, static_cast<size_t>(total_row_w) * 4U);
      }

      // Draw each rounded keycap pill + DrawTextW glyph mask into pill_dib_.
      int cursor_x = 0;
      for (size_t ci = 0; ci < chips.size(); ++ci) {
        const MeasuredChip& chip = chips[ci];
        double r = std::clamp(chip_radius, 1.0,
                              0.5 * static_cast<double>((std::min)(chip.width,
                                                                   chip_h)));
        double hx = static_cast<double>(chip.width) * 0.5 - r;
        double hy = static_cast<double>(chip_h) * 0.5 - r;
        double mx = static_cast<double>(chip.width) * 0.5;
        double my = static_cast<double>(chip_h) * 0.5;

        // Clear text_dib_ region to black and draw crisp white glyph text.
        if (!text_dib_.EnsureSize(chip.width, chip_h)) {
          cursor_x += chip.width + chip_gap;
          continue;
        }
        for (int py = 0; py < chip_h; ++py) {
          std::memset(
              text_dib_.bits +
                  static_cast<size_t>(py) *
                      static_cast<size_t>(text_dib_.width) * 4U,
              0, static_cast<size_t>(chip.width) * 4U);
        }
        RECT text_rc = {0, 0, chip.width, chip_h};
        HGDIOBJ prev_f = ::SelectObject(text_dib_.dc, key_font_);
        ::SetBkMode(text_dib_.dc, TRANSPARENT);
        ::SetTextColor(text_dib_.dc, RGB(255, 255, 255));
        ::DrawTextW(text_dib_.dc, chip.text.c_str(),
                    static_cast<int>(chip.text.size()), &text_rc,
                    DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
        ::SelectObject(text_dib_.dc, prev_f);
        ::GdiFlush();

        for (int py = 0; py < chip_h; ++py) {
          double cy = static_cast<double>(py) + 0.5;
          double dy = std::abs(cy - my) - hy;
          const uint8_t* t_row =
              text_dib_.bits +
              static_cast<size_t>(py) * static_cast<size_t>(text_dib_.width) *
                  4U;
          uint8_t* p_row =
              pill_dib_.bits +
              static_cast<size_t>(py) * static_cast<size_t>(pill_dib_.width) *
                  4U +
              static_cast<size_t>(cursor_x) * 4U;

          for (int px = 0; px < chip.width; ++px) {
            double cx = static_cast<double>(px) + 0.5;
            double dx = std::abs(cx - mx) - hx;
            double out_dist =
                std::hypot((std::max)(dx, 0.0), (std::max)(dy, 0.0));
            double in_dist = (std::min)((std::max)(dx, dy), 0.0);
            double sdf = out_dist + in_dist - r;
            double pill_cov = std::clamp(0.5 - sdf, 0.0, 1.0);
            if (pill_cov <= 0.0) continue;

            // Fill + 1px inner border in premultiplied float, then ink glyph.
            double a_fill = surf_alpha * pill_cov;
            double b_pm = static_cast<double>(surf_b) * a_fill;
            double g_pm = static_cast<double>(surf_g) * a_fill;
            double r_pm = static_cast<double>(surf_r) * a_fill;
            double a_pm = a_fill;

            double border_band =
                std::clamp(1.0 - std::abs(sdf + 0.5), 0.0, 1.0) * pill_cov;
            if (border_band > 0.0) {
              double ab = border_alpha * border_band;
              b_pm = static_cast<double>(border_b) * ab + b_pm * (1.0 - ab);
              g_pm = static_cast<double>(border_g) * ab + g_pm * (1.0 - ab);
              r_pm = static_cast<double>(border_r) * ab + r_pm * (1.0 - ab);
              a_pm = ab + a_pm * (1.0 - ab);
            }

            const uint8_t* tp = t_row + static_cast<size_t>(px) * 4U;
            uint8_t glyph_raw = (std::max)(tp[0], (std::max)(tp[1], tp[2]));
            if (glyph_raw > 0) {
              double ag = static_cast<double>(glyph_raw) / 255.0;
              b_pm = static_cast<double>(ink_b) * ag + b_pm * (1.0 - ag);
              g_pm = static_cast<double>(ink_g) * ag + g_pm * (1.0 - ag);
              r_pm = static_cast<double>(ink_r) * ag + r_pm * (1.0 - ag);
              a_pm = ag + a_pm * (1.0 - ag);
            }

            uint8_t* dst = p_row + static_cast<size_t>(px) * 4U;
            dst[0] = static_cast<uint8_t>(std::clamp(std::lround(b_pm), 0L, 255L));
            dst[1] = static_cast<uint8_t>(std::clamp(std::lround(g_pm), 0L, 255L));
            dst[2] = static_cast<uint8_t>(std::clamp(std::lround(r_pm), 0L, 255L));
            dst[3] = static_cast<uint8_t>(
                std::clamp(std::lround(a_pm * 255.0), 0L, 255L));
          }
        }
        cursor_x += chip.width + chip_gap;
      }

      // Copy target region into dst_dib_, AlphaBlend pill_dib_ onto dst_dib_, and copy back.
      const int copy_w = clip_x1 - clip_x0;
      const int copy_h = clip_y1 - clip_y0;
      const int src_off_x = clip_x0 - row_x;
      const int src_off_y = clip_y0 - row_y;
      const size_t work_stride = static_cast<size_t>(out_w_) * 4U;

      for (int y = 0; y < copy_h; ++y) {
        const uint8_t* src_row =
            work_bgra_.data() +
            static_cast<size_t>(clip_y0 + y) * work_stride +
            static_cast<size_t>(clip_x0) * 4U;
        uint8_t* dst_row =
            dst_dib_.bits +
            static_cast<size_t>(y) * static_cast<size_t>(dst_dib_.width) * 4U;
        std::memcpy(dst_row, src_row, static_cast<size_t>(copy_w) * 4U);
      }

      BLENDFUNCTION bf = {};
      bf.BlendOp = AC_SRC_OVER;
      bf.BlendFlags = 0;
      bf.SourceConstantAlpha = static_cast<BYTE>(
          std::clamp(static_cast<int>(std::lround(badge.opacity * 255.0)), 0,
                     255));
      bf.AlphaFormat = AC_SRC_ALPHA;

      ::AlphaBlend(dst_dib_.dc, 0, 0, copy_w, copy_h, pill_dib_.dc, src_off_x,
                   src_off_y, copy_w, copy_h, bf);
      ::GdiFlush();

      for (int y = 0; y < copy_h; ++y) {
        const uint8_t* src_row =
            dst_dib_.bits +
            static_cast<size_t>(y) * static_cast<size_t>(dst_dib_.width) * 4U;
        uint8_t* dst_row =
            work_bgra_.data() +
            static_cast<size_t>(clip_y0 + y) * work_stride +
            static_cast<size_t>(clip_x0) * 4U;
        for (int x = 0; x < copy_w; ++x) {
          dst_row[static_cast<size_t>(x) * 4U + 0] =
              src_row[static_cast<size_t>(x) * 4U + 0];
          dst_row[static_cast<size_t>(x) * 4U + 1] =
              src_row[static_cast<size_t>(x) * 4U + 1];
          dst_row[static_cast<size_t>(x) * 4U + 2] =
              src_row[static_cast<size_t>(x) * 4U + 2];
          dst_row[static_cast<size_t>(x) * 4U + 3] = 0xFF;
        }
      }
    }
  }

  int out_w_ = 0;
  int out_h_ = 0;
  bool is_dark_ = false;
  std::string keystroke_pos_ = "bottomCenter";
  StudioVideoRect video_rect_;
  int ix0_ = 0;
  int iy0_ = 0;
  int ix1_ = 0;
  int iy1_ = 0;
  int mask_w_ = 0;
  int mask_h_ = 0;
  std::vector<uint8_t> backdrop_bgra_;
  std::vector<uint8_t> work_bgra_;
  std::vector<uint8_t> corner_alpha_;
  std::vector<int> sx_floor_;
  std::vector<int> sx_ceil_;
  std::vector<int> fx_weight_;
  std::vector<const StudioKeystrokeEvent*> sorted_keys_;
  HFONT key_font_ = nullptr;
  DibSectionBuffer text_dib_;
  DibSectionBuffer pill_dib_;
  DibSectionBuffer dst_dib_;
};

class WebcamFrameReader {
 public:
  bool Open(const std::wstring& path, int64_t seek_ms) {
    Reset();
    if (path.empty()) return false;

    auto hw_attrs = CreateStudioMfAttributes(true, true);
    if (FAILED(::MFCreateSourceReaderFromURL(path.c_str(), hw_attrs.Get(),
                                             &reader_)) ||
        !reader_) {
      auto sw_attrs = CreateStudioMfAttributes(true, false);
      if (FAILED(::MFCreateSourceReaderFromURL(path.c_str(), sw_attrs.Get(),
                                               &reader_)) ||
          !reader_) {
        return false;
      }
    }

    ComPtr<IMFMediaType> rgb_type;
    ::MFCreateMediaType(&rgb_type);
    if (!rgb_type) {
      Reset();
      return false;
    }
    rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
    if (FAILED(reader_->SetCurrentMediaType(
            static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), nullptr,
            rgb_type.Get()))) {
      Reset();
      return false;
    }

    RefreshFormat();
    if (width_ < 2 || height_ < 2) {
      Reset();
      return false;
    }

    if (seek_ms > 0) {
      PROPVARIANT seek_var;
      ::PropVariantInit(&seek_var);
      seek_var.vt = VT_I8;
      seek_var.hVal.QuadPart = seek_ms * 10000LL;
      reader_->SetCurrentPosition(GUID_NULL, seek_var);
      ::PropVariantClear(&seek_var);
    }

    eof_ = false;
    return true;
  }

  void Reset() {
    reader_.Reset();
    width_ = 0;
    height_ = 0;
    stride_ = 0;
    eof_ = true;
    current_bgra_.clear();
    current_w_ = 0;
    current_h_ = 0;
    current_stride_ = 0;
    pending_bgra_.clear();
    pending_w_ = 0;
    pending_h_ = 0;
    pending_stride_ = 0;
    pending_ms_ = -1;
  }

  bool AdvanceTo(int64_t target_ms,
                 const uint8_t** out_bgra,
                 int* out_w,
                 int* out_h,
                 int32_t* out_stride) {
    if (!reader_) return false;
    if (!eof_ && pending_ms_ < 0) {
      PullNext();
    }
    while (pending_ms_ >= 0 && pending_ms_ <= target_ms) {
      current_bgra_.swap(pending_bgra_);
      current_w_ = pending_w_;
      current_h_ = pending_h_;
      current_stride_ = pending_stride_;
      pending_ms_ = -1;
      if (!eof_) {
        PullNext();
      }
    }

    if (!current_bgra_.empty() && current_w_ > 0 && current_h_ > 0) {
      *out_bgra = current_bgra_.data();
      *out_w = current_w_;
      *out_h = current_h_;
      *out_stride = current_stride_;
      return true;
    }
    if (!pending_bgra_.empty() && pending_ms_ >= 0 &&
        (pending_ms_ - target_ms) <= 500 && pending_w_ > 0 &&
        pending_h_ > 0) {
      *out_bgra = pending_bgra_.data();
      *out_w = pending_w_;
      *out_h = pending_h_;
      *out_stride = pending_stride_;
      return true;
    }
    return false;
  }

 private:
  void RefreshFormat() {
    ComPtr<IMFMediaType> cur_mt;
    if (SUCCEEDED(reader_->GetCurrentMediaType(
            static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
            &cur_mt)) &&
        cur_mt) {
      UINT32 w = 0;
      UINT32 h = 0;
      if (SUCCEEDED(::MFGetAttributeSize(cur_mt.Get(), MF_MT_FRAME_SIZE, &w,
                                       &h)) &&
          w >= 2 && h >= 2) {
        width_ = w;
        height_ = h;
        stride_ = static_cast<INT32>(w * 4U);
        UINT32 stride_u = 0;
        if (SUCCEEDED(cur_mt->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride_u)) &&
            stride_u != 0) {
          stride_ = static_cast<INT32>(stride_u);
        }
      }
    }
  }

  void PullNext() {
    if (!reader_ || eof_) return;
    for (int attempts = 0; attempts < 32; ++attempts) {
      DWORD flags = 0;
      LONGLONG ts = 0;
      ComPtr<IMFSample> sample;
      HRESULT hr = reader_->ReadSample(
          static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0, nullptr,
          &flags, &ts, &sample);
      if (FAILED(hr)) {
        eof_ = true;
        pending_ms_ = -1;
        return;
      }
      if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
        RefreshFormat();
      }
      if (flags & MF_SOURCE_READERF_ENDOFSTREAM) {
        eof_ = true;
        pending_ms_ = -1;
        return;
      }
      if (!sample) continue;

      UINT32 abs_stride =
          static_cast<UINT32>(stride_ >= 0 ? stride_ : -stride_);
      DWORD min_row_bytes = width_ * 4U;
      DWORD req_bytes = abs_stride * height_;
      if (width_ < 2 || height_ < 2 || abs_stride < min_row_bytes) {
        continue;
      }

      ComPtr<IMFMediaBuffer> buf;
      if (FAILED(sample->ConvertToContiguousBuffer(&buf)) || !buf) {
        continue;
      }
      BYTE* sdata = nullptr;
      DWORD slen = 0;
      if (FAILED(buf->Lock(&sdata, nullptr, &slen))) {
        continue;
      }
      if (slen >= req_bytes) {
        pending_bgra_.resize(static_cast<size_t>(req_bytes));
        std::memcpy(pending_bgra_.data(), sdata, static_cast<size_t>(req_bytes));
        pending_w_ = static_cast<int>(width_);
        pending_h_ = static_cast<int>(height_);
        pending_stride_ = stride_;
        pending_ms_ = (std::max<int64_t>)(0, ts / 10000LL);
        buf->Unlock();
        return;
      }
      buf->Unlock();
    }
    pending_ms_ = -1;
  }

  ComPtr<IMFSourceReader> reader_;
  UINT32 width_ = 0;
  UINT32 height_ = 0;
  INT32 stride_ = 0;
  bool eof_ = true;
  std::vector<uint8_t> current_bgra_;
  int current_w_ = 0;
  int current_h_ = 0;
  int32_t current_stride_ = 0;
  std::vector<uint8_t> pending_bgra_;
  int pending_w_ = 0;
  int pending_h_ = 0;
  int32_t pending_stride_ = 0;
  int64_t pending_ms_ = -1;
};

class ProgressThrottle {
 public:
  explicit ProgressThrottle(VideoStudioExporter::ProgressCallback cb)
      : cb_(std::move(cb)) {}

  void Report(double progress, bool force = false) {
    if (!cb_) return;
    double clamped = std::clamp(progress, 0.0, 1.0);
    auto now = std::chrono::steady_clock::now();
    if (!force && last_value_ >= 0.0) {
      auto elapsed_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                            now - last_time_)
                            .count();
      if (elapsed_ms < 80 && std::abs(clamped - last_value_) < 0.015) {
        return;
      }
    }
    last_value_ = clamped;
    last_time_ = now;
    cb_(clamped);
  }

 private:
  VideoStudioExporter::ProgressCallback cb_;
  double last_value_ = -1.0;
  std::chrono::steady_clock::time_point last_time_{};
};

}  // namespace

void VideoStudioExporter::Cancel() {
  cancelled_.store(true, std::memory_order_release);
}

bool VideoStudioExporter::IsCancelled() const {
  return cancelled_.load(std::memory_order_acquire);
}

bool VideoStudioExporter::ExportMp4(const StudioExportRecipe& recipe,
                                    ProgressCallback on_progress) {
  if (recipe.video_path.empty() || recipe.target_path.empty() ||
      recipe.output_width < 16 || recipe.output_height < 16) {
    return false;
  }
  if (IsCancelled()) return false;

  const int out_w = (std::max)(16, recipe.output_width & ~1);
  const int out_h = (std::max)(16, recipe.output_height & ~1);
  EnsureParentDirectoryExists(recipe.target_path);
  ::DeleteFileW(recipe.target_path.c_str());

  HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
  HRESULT mf_hr = ::MFStartup(MF_VERSION);
  bool did_mf = SUCCEEDED(mf_hr);

  bool success = false;
  ProgressThrottle throttle(std::move(on_progress));

  if (did_mf) {
    do {
      ComPtr<IMFSourceReader> reader;
      auto hw_reader_attrs = CreateStudioMfAttributes(true, true);
      if (FAILED(::MFCreateSourceReaderFromURL(recipe.video_path.c_str(),
                                               hw_reader_attrs.Get(),
                                               &reader)) ||
          !reader) {
        auto sw_reader_attrs = CreateStudioMfAttributes(true, false);
        if (FAILED(::MFCreateSourceReaderFromURL(recipe.video_path.c_str(),
                                                 sw_reader_attrs.Get(),
                                                 &reader)) ||
            !reader) {
          break;
        }
      }

      DWORD in_v_idx = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
      DWORD in_a_idx = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);
      bool found_v = false;
      bool found_a = false;
      for (DWORD idx = 0; idx < 16; ++idx) {
        ComPtr<IMFMediaType> native_mt;
        if (FAILED(reader->GetNativeMediaType(idx, 0, &native_mt)) ||
            !native_mt) {
          break;
        }
        GUID maj = GUID_NULL;
        if (SUCCEEDED(native_mt->GetGUID(MF_MT_MAJOR_TYPE, &maj))) {
          if (!found_v && maj == MFMediaType_Video) {
            in_v_idx = idx;
            found_v = true;
          } else if (!found_a && maj == MFMediaType_Audio) {
            in_a_idx = idx;
            found_a = true;
          }
        }
      }
      if (!found_v) break;

      ComPtr<IMFMediaType> rgb_type;
      ::MFCreateMediaType(&rgb_type);
      rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
      if (FAILED(
              reader->SetCurrentMediaType(in_v_idx, nullptr, rgb_type.Get()))) {
        break;
      }

      ComPtr<IMFMediaType> actual_v;
      if (FAILED(reader->GetCurrentMediaType(in_v_idx, &actual_v)) ||
          !actual_v) {
        break;
      }

      UINT32 vw = 0;
      UINT32 vh = 0;
      if (FAILED(::MFGetAttributeSize(actual_v.Get(), MF_MT_FRAME_SIZE, &vw,
                                      &vh)) ||
          vw < 2 || vh < 2) {
        break;
      }

      UINT32 fps_num = 60;
      UINT32 fps_den = 1;
      if (FAILED(::MFGetAttributeRatio(actual_v.Get(), MF_MT_FRAME_RATE,
                                       &fps_num, &fps_den)) ||
          fps_num == 0 || fps_den == 0) {
        fps_num = 60;
        fps_den = 1;
      }

      UINT32 stride_u = 0;
      INT32 src_stride = static_cast<INT32>(vw * 4);
      if (SUCCEEDED(actual_v->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride_u)) &&
          stride_u != 0) {
        src_stride = static_cast<INT32>(stride_u);
      }

      int64_t total_ms = 0;
      {
        PROPVARIANT dur_var;
        ::PropVariantInit(&dur_var);
        if (SUCCEEDED(reader->GetPresentationAttribute(
                static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE),
                MF_PD_DURATION, &dur_var))) {
          if (dur_var.vt == VT_UI8) {
            total_ms = static_cast<int64_t>(dur_var.uhVal.QuadPart / 10000ULL);
          } else if (dur_var.vt == VT_I8) {
            total_ms = dur_var.hVal.QuadPart / 10000LL;
          }
          ::PropVariantClear(&dur_var);
        }
      }

      int64_t eff_start_ms = (std::max<int64_t>)(0, recipe.start_ms);
      int64_t eff_end_ms =
          (recipe.end_ms > eff_start_ms) ? recipe.end_ms : total_ms;
      if (total_ms > 0) {
        eff_end_ms = (std::min)(eff_end_ms, total_ms);
      }
      if (eff_end_ms <= eff_start_ms) break;
      int64_t span_ms = (std::max<int64_t>)(1, eff_end_ms - eff_start_ms);

      bool has_audio = false;
      ComPtr<IMFMediaType> pcm_req;
      ::MFCreateMediaType(&pcm_req);
      pcm_req->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
      pcm_req->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
      pcm_req->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
      pcm_req->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, 48000);
      pcm_req->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 2);
      pcm_req->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 4);
      pcm_req->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 192000);
      if (found_a &&
          SUCCEEDED(
              reader->SetCurrentMediaType(in_a_idx, nullptr, pcm_req.Get()))) {
        has_audio = true;
      }

      ComPtr<IMFSinkWriter> writer;
      auto hw_writer_attrs = CreateStudioMfAttributes(false, true);
      if (FAILED(::MFCreateSinkWriterFromURL(recipe.target_path.c_str(),
                                             nullptr, hw_writer_attrs.Get(),
                                             &writer)) ||
          !writer) {
        if (FAILED(::MFCreateSinkWriterFromURL(recipe.target_path.c_str(),
                                               nullptr, nullptr, &writer)) ||
            !writer) {
          break;
        }
      }

      DWORD out_v_idx = 0;
      ComPtr<IMFMediaType> v_out;
      ::MFCreateMediaType(&v_out);
      v_out->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      v_out->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
      v_out->SetUINT32(
          MF_MT_AVG_BITRATE,
          static_cast<UINT32>(std::clamp<UINT64>(
              static_cast<UINT64>(out_w) * static_cast<UINT64>(out_h) * 6ULL,
              4000000ULL, 25000000ULL)));
      v_out->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
      ::MFSetAttributeSize(v_out.Get(), MF_MT_FRAME_SIZE,
                           static_cast<UINT32>(out_w),
                           static_cast<UINT32>(out_h));
      ::MFSetAttributeRatio(v_out.Get(), MF_MT_FRAME_RATE, fps_num, fps_den);
      ::MFSetAttributeRatio(v_out.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
      if (FAILED(writer->AddStream(v_out.Get(), &out_v_idx))) break;

      ComPtr<IMFMediaType> v_in;
      ::MFCreateMediaType(&v_in);
      v_in->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      v_in->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
      v_in->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
      ::MFSetAttributeSize(v_in.Get(), MF_MT_FRAME_SIZE,
                           static_cast<UINT32>(out_w),
                           static_cast<UINT32>(out_h));
      ::MFSetAttributeRatio(v_in.Get(), MF_MT_FRAME_RATE, fps_num, fps_den);
      ::MFSetAttributeRatio(v_in.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
      if (FAILED(writer->SetInputMediaType(out_v_idx, v_in.Get(), nullptr))) {
        break;
      }

      DWORD out_a_idx = 1;
      bool writer_has_audio = false;
      if (has_audio) {
        ComPtr<IMFMediaType> a_out;
        ::MFCreateMediaType(&a_out);
        a_out->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        a_out->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_AAC);
        a_out->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        a_out->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, 48000);
        a_out->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 2);
        a_out->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 24000);

        if (SUCCEEDED(writer->AddStream(a_out.Get(), &out_a_idx)) &&
            SUCCEEDED(writer->SetInputMediaType(out_a_idx, pcm_req.Get(),
                                                nullptr))) {
          writer_has_audio = true;
        }
      }

      if (FAILED(writer->BeginWriting())) break;

      StudioCompositor compositor;
      if (!compositor.Initialize(recipe, out_w, out_h, recipe.video_rect)) {
        break;
      }

      WebcamFrameReader cam_reader;
      bool has_webcam_reader = false;
      if (!recipe.webcam_path.empty() && recipe.webcam.enabled) {
        has_webcam_reader = cam_reader.Open(recipe.webcam_path, eff_start_ms);
      }

      int64_t start_100ns = eff_start_ms * 10000LL;
      int64_t end_100ns = eff_end_ms * 10000LL;
      {
        PROPVARIANT seek_var;
        ::PropVariantInit(&seek_var);
        seek_var.vt = VT_I8;
        seek_var.hVal.QuadPart = start_100ns;
        reader->SetCurrentPosition(GUID_NULL, seek_var);
        ::PropVariantClear(&seek_var);
      }

      throttle.Report(0.0, true);

      bool write_ok = true;
      bool v_done = false;
      bool a_done = !writer_has_audio;
      bool v_eof = false;
      bool a_eof = !writer_has_audio;
      int64_t last_out_v_ts = -1;
      int64_t last_out_a_ts = -1;
      int64_t frames_written = 0;

      const DWORD out_row_bytes = static_cast<DWORD>(out_w) * 4U;
      const DWORD out_bytes = out_row_bytes * static_cast<DWORD>(out_h);

      while (!(v_done && a_done) && !(v_eof && a_eof)) {
        if (IsCancelled()) {
          write_ok = false;
          break;
        }

        DWORD stream_idx = 0;
        DWORD flags = 0;
        LONGLONG ts = 0;
        ComPtr<IMFSample> sample;
        HRESULT rhr = reader->ReadSample(
            static_cast<DWORD>(MF_SOURCE_READER_ANY_STREAM), 0, &stream_idx,
            &flags, &ts, &sample);
        if (FAILED(rhr)) {
          write_ok = false;
          break;
        }

        if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
          if (stream_idx == in_v_idx) {
            ComPtr<IMFMediaType> cur_v;
            if (SUCCEEDED(reader->GetCurrentMediaType(in_v_idx, &cur_v)) &&
                cur_v) {
              ::MFGetAttributeSize(cur_v.Get(), MF_MT_FRAME_SIZE, &vw, &vh);
              UINT32 new_stride = 0;
              if (SUCCEEDED(cur_v->GetUINT32(MF_MT_DEFAULT_STRIDE, &new_stride)) &&
                  new_stride != 0) {
                src_stride = static_cast<INT32>(new_stride);
              }
            }
          }
        }

        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) {
          if (stream_idx == in_v_idx) {
            v_eof = true;
            v_done = true;
          } else if (writer_has_audio && stream_idx == in_a_idx) {
            a_eof = true;
            a_done = true;
          } else {
            break;
          }
          if (!sample) continue;
        }
        if (!sample) continue;

        if (stream_idx == in_v_idx && !v_done) {
          if (ts < start_100ns) continue;
          if (ts > end_100ns) {
            v_done = true;
            continue;
          }

          int64_t rel_ts = (std::max<int64_t>)(0, ts - start_100ns);
          int64_t source_ms = (std::max<int64_t>)(eff_start_ms, ts / 10000LL);
          LONGLONG dur = 0;
          sample->GetSampleDuration(&dur);
          if (dur <= 0) {
            dur = (static_cast<LONGLONG>(fps_den) * 10000000LL) /
                  static_cast<LONGLONG>(fps_num);
          }

          UINT32 abs_stride = static_cast<UINT32>(
              src_stride >= 0 ? src_stride : -src_stride);
          DWORD req_src_bytes = abs_stride * vh;
          DWORD min_row_bytes = vw * 4U;

          ComPtr<IMFMediaBuffer> src_buf;
          if (SUCCEEDED(sample->ConvertToContiguousBuffer(&src_buf)) &&
              src_buf) {
            BYTE* sdata = nullptr;
            DWORD slen = 0;
            if (SUCCEEDED(src_buf->Lock(&sdata, nullptr, &slen))) {
              if (abs_stride >= min_row_bytes && slen >= req_src_bytes) {
                const uint8_t* cam_ptr = nullptr;
                int cam_w = 0;
                int cam_h = 0;
                int32_t cam_stride = 0;
                if (has_webcam_reader) {
                  cam_reader.AdvanceTo(source_ms, &cam_ptr, &cam_w, &cam_h,
                                       &cam_stride);
                }
                // Gene - Dec, 26, 2026: composite optional companion webcam frame alongside screen frame
                // const auto& comp_bgra = compositor.Composite(
                //     sdata, static_cast<int>(vw), static_cast<int>(vh),
                //     src_stride, recipe, source_ms);
                const auto& comp_bgra = compositor.Composite(
                    sdata, static_cast<int>(vw), static_cast<int>(vh),
                    src_stride, recipe, source_ms, cam_ptr, cam_w, cam_h,
                    cam_stride);

                ComPtr<IMFMediaBuffer> dst_buf;
                if (SUCCEEDED(::MFCreateMemoryBuffer(out_bytes, &dst_buf)) &&
                    dst_buf) {
                  BYTE* ddata = nullptr;
                  if (SUCCEEDED(dst_buf->Lock(&ddata, nullptr, nullptr))) {
                    // IMFSinkWriter RGB32 expects bottom-up rows.
                    for (int r = 0; r < out_h; ++r) {
                      int src_r = out_h - 1 - r;
                      std::memcpy(
                          ddata + static_cast<size_t>(r) * out_row_bytes,
                          comp_bgra.data() +
                              static_cast<size_t>(src_r) * out_row_bytes,
                          out_row_bytes);
                    }
                    dst_buf->Unlock();
                    dst_buf->SetCurrentLength(out_bytes);

                    ComPtr<IMFSample> out_sample;
                    if (SUCCEEDED(::MFCreateSample(&out_sample)) && out_sample) {
                      int64_t out_ts = rel_ts;
                      if (out_ts <= last_out_v_ts) {
                        out_ts = last_out_v_ts + 10000LL;
                      }
                      last_out_v_ts = out_ts;
                      out_sample->AddBuffer(dst_buf.Get());
                      out_sample->SetSampleTime(out_ts);
                      out_sample->SetSampleDuration(dur);
                      if (FAILED(writer->WriteSample(out_v_idx,
                                                     out_sample.Get()))) {
                        write_ok = false;
                      } else {
                        ++frames_written;
                        double p = static_cast<double>(source_ms - eff_start_ms) /
                                   static_cast<double>(span_ms);
                        throttle.Report(p * 0.96);
                      }
                    }
                  }
                }
              }
              src_buf->Unlock();
            }
          }
        } else if (writer_has_audio && stream_idx == in_a_idx && !a_done) {
          if (ts < start_100ns) continue;
          if (ts > end_100ns) {
            a_done = true;
            continue;
          }
          int64_t rel_ts = (std::max<int64_t>)(0, ts - start_100ns);
          int64_t out_ts = rel_ts;
          if (out_ts <= last_out_a_ts) {
            out_ts = last_out_a_ts + 10000LL;
          }
          last_out_a_ts = out_ts;
          sample->SetSampleTime(out_ts);
          if (FAILED(writer->WriteSample(out_a_idx, sample.Get()))) {
            write_ok = false;
          }
        }

        if (!write_ok) break;
      }

      if (write_ok && !IsCancelled() && frames_written > 0 &&
          SUCCEEDED(writer->Finalize())) {
        throttle.Report(1.0, true);
        success = true;
      }
      cam_reader.Reset();
    } while (false);
  }

  if (!success) {
    ::DeleteFileW(recipe.target_path.c_str());
  }
  if (did_mf) ::MFShutdown();
  if (did_com) ::CoUninitialize();
  return success;
}

bool VideoStudioExporter::ExportGif(const StudioExportRecipe& recipe,
                                    ProgressCallback on_progress) {
  if (recipe.video_path.empty() || recipe.target_path.empty() ||
      recipe.output_width < 16 || recipe.output_height < 16) {
    return false;
  }
  if (IsCancelled()) return false;

  EnsureParentDirectoryExists(recipe.target_path);
  ::DeleteFileW(recipe.target_path.c_str());

  HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
  HRESULT mf_hr = ::MFStartup(MF_VERSION);
  bool did_mf = SUCCEEDED(mf_hr);

  bool success = false;
  ProgressThrottle throttle(std::move(on_progress));

  if (did_mf) {
    do {
      ComPtr<IMFSourceReader> reader;
      auto hw_reader_attrs = CreateStudioMfAttributes(true, true);
      if (FAILED(::MFCreateSourceReaderFromURL(recipe.video_path.c_str(),
                                               hw_reader_attrs.Get(),
                                               &reader)) ||
          !reader) {
        auto sw_reader_attrs = CreateStudioMfAttributes(true, false);
        if (FAILED(::MFCreateSourceReaderFromURL(recipe.video_path.c_str(),
                                                 sw_reader_attrs.Get(),
                                                 &reader)) ||
            !reader) {
          break;
        }
      }

      ComPtr<IMFMediaType> rgb_type;
      ::MFCreateMediaType(&rgb_type);
      rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
      if (FAILED(reader->SetCurrentMediaType(
              static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), nullptr,
              rgb_type.Get()))) {
        break;
      }

      ComPtr<IMFMediaType> actual_v;
      if (FAILED(reader->GetCurrentMediaType(
              static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
              &actual_v)) ||
          !actual_v) {
        break;
      }

      UINT32 vw = 0;
      UINT32 vh = 0;
      if (FAILED(::MFGetAttributeSize(actual_v.Get(), MF_MT_FRAME_SIZE, &vw,
                                      &vh)) ||
          vw < 2 || vh < 2) {
        break;
      }

      INT32 src_stride = static_cast<INT32>(vw * 4);
      UINT32 stride_u = 0;
      if (SUCCEEDED(actual_v->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride_u)) &&
          stride_u != 0) {
        src_stride = static_cast<INT32>(stride_u);
      }

      int64_t total_ms = 0;
      {
        PROPVARIANT dur_var;
        ::PropVariantInit(&dur_var);
        if (SUCCEEDED(reader->GetPresentationAttribute(
                static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE),
                MF_PD_DURATION, &dur_var))) {
          if (dur_var.vt == VT_UI8) {
            total_ms = static_cast<int64_t>(dur_var.uhVal.QuadPart / 10000ULL);
          } else if (dur_var.vt == VT_I8) {
            total_ms = dur_var.hVal.QuadPart / 10000LL;
          }
          ::PropVariantClear(&dur_var);
        }
      }

      int64_t eff_start_ms = (std::max<int64_t>)(0, recipe.start_ms);
      int64_t eff_end_ms =
          (recipe.end_ms > eff_start_ms) ? recipe.end_ms : total_ms;
      if (total_ms > 0) eff_end_ms = (std::min)(eff_end_ms, total_ms);
      if (eff_end_ms <= eff_start_ms) eff_end_ms = eff_start_ms + 500;
      int64_t span_ms = (std::max<int64_t>)(100, eff_end_ms - eff_start_ms);

      int clamped_fps = std::clamp(recipe.gif_fps, 1, 30);
      int64_t step_ms = (std::max<int64_t>)(33, 1000 / clamped_fps);
      int64_t step_100ns = step_ms * 10000LL;
      USHORT delay_cs =
          static_cast<USHORT>((std::max<int64_t>)(3, (step_ms + 5) / 10));

      double gif_scale = 1.0;
      if (recipe.gif_max_width > 0 &&
          recipe.output_width > recipe.gif_max_width) {
        gif_scale = static_cast<double>(recipe.gif_max_width) /
                    static_cast<double>(recipe.output_width);
      }
      int out_w = (std::max)(
          16, static_cast<int>(std::lround(recipe.output_width * gif_scale)));
      int out_h = (std::max)(
          16, static_cast<int>(std::lround(recipe.output_height * gif_scale)));
      StudioVideoRect scaled_rect = {
          recipe.video_rect.x * gif_scale,
          recipe.video_rect.y * gif_scale,
          recipe.video_rect.width * gif_scale,
          recipe.video_rect.height * gif_scale,
          recipe.video_rect.corner_radius * gif_scale,
      };

      ComPtr<IWICImagingFactory> factory;
      if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                    CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(&factory))) ||
          !factory) {
        break;
      }

      ComPtr<IWICStream> wic_stream;
      if (FAILED(factory->CreateStream(&wic_stream)) || !wic_stream) break;
      if (FAILED(wic_stream->InitializeFromFilename(recipe.target_path.c_str(),
                                                    GENERIC_WRITE))) {
        break;
      }

      ComPtr<IWICBitmapEncoder> encoder;
      if (FAILED(factory->CreateEncoder(GUID_ContainerFormatGif, nullptr,
                                        &encoder)) ||
          !encoder) {
        break;
      }
      if (FAILED(
              encoder->Initialize(wic_stream.Get(), WICBitmapEncoderNoCache))) {
        break;
      }

      {
        ComPtr<IWICMetadataQueryWriter> container_meta;
        if (SUCCEEDED(encoder->GetMetadataQueryWriter(&container_meta)) &&
            container_meta) {
          static BYTE kNetscapeApp[11] = {'N', 'E', 'T', 'S', 'C', 'A',
                                          'P', 'E', '2', '.', '0'};
          PROPVARIANT app_var;
          ::PropVariantInit(&app_var);
          app_var.vt = VT_UI1 | VT_VECTOR;
          app_var.caub.cElems = 11;
          app_var.caub.pElems = kNetscapeApp;
          container_meta->SetMetadataByName(L"/appext/Application", &app_var);

          static BYTE kLoopData[5] = {3, 1, 0, 0, 0};
          PROPVARIANT data_var;
          ::PropVariantInit(&data_var);
          data_var.vt = VT_UI1 | VT_VECTOR;
          data_var.caub.cElems = 5;
          data_var.caub.pElems = kLoopData;
          container_meta->SetMetadataByName(L"/appext/Data", &data_var);
        }
      }

      StudioCompositor compositor;
      if (!compositor.Initialize(recipe, out_w, out_h, scaled_rect)) {
        break;
      }

      WebcamFrameReader cam_reader;
      bool has_webcam_reader = false;
      if (!recipe.webcam_path.empty() && recipe.webcam.enabled) {
        has_webcam_reader = cam_reader.Open(recipe.webcam_path, eff_start_ms);
      }

      {
        PROPVARIANT seek_var;
        ::PropVariantInit(&seek_var);
        seek_var.vt = VT_I8;
        seek_var.hVal.QuadPart = eff_start_ms * 10000LL;
        reader->SetCurrentPosition(GUID_NULL, seek_var);
        ::PropVariantClear(&seek_var);
      }

      throttle.Report(0.0, true);

      int64_t next_ts = eff_start_ms * 10000LL;
      int64_t end_ts = eff_end_ms * 10000LL;
      int frames_written = 0;

      while (frames_written < 900) {
        if (IsCancelled()) break;

        DWORD flags = 0;
        LONGLONG ts = 0;
        ComPtr<IMFSample> sample;
        HRESULT rhr = reader->ReadSample(
            static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0, nullptr,
            &flags, &ts, &sample);
        if (FAILED(rhr)) break;
        if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
          ComPtr<IMFMediaType> cur_v;
          if (SUCCEEDED(reader->GetCurrentMediaType(
                  static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                  &cur_v)) &&
              cur_v) {
            ::MFGetAttributeSize(cur_v.Get(), MF_MT_FRAME_SIZE, &vw, &vh);
            src_stride = static_cast<INT32>(vw * 4);
            UINT32 new_stride = 0;
            if (SUCCEEDED(cur_v->GetUINT32(MF_MT_DEFAULT_STRIDE, &new_stride)) &&
                new_stride != 0) {
              src_stride = static_cast<INT32>(new_stride);
            }
          }
        }
        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
        if (!sample) continue;
        if (ts > end_ts) break;
        if (ts < next_ts) continue;

        UINT32 abs_stride = static_cast<UINT32>(
            src_stride >= 0 ? src_stride : -src_stride);
        DWORD req_bytes = abs_stride * vh;
        DWORD min_row_bytes = vw * 4U;

        ComPtr<IMFMediaBuffer> buf;
        if (FAILED(sample->ConvertToContiguousBuffer(&buf)) || !buf) continue;
        BYTE* sdata = nullptr;
        DWORD slen = 0;
        if (FAILED(buf->Lock(&sdata, nullptr, &slen))) continue;

        bool valid_frame = (abs_stride >= min_row_bytes && slen >= req_bytes);
        std::vector<uint8_t> comp_copy;
        if (valid_frame) {
          int64_t source_ms = (std::max<int64_t>)(eff_start_ms, ts / 10000LL);
          const uint8_t* cam_ptr = nullptr;
          int cam_w = 0;
          int cam_h = 0;
          int32_t cam_stride = 0;
          if (has_webcam_reader) {
            cam_reader.AdvanceTo(source_ms, &cam_ptr, &cam_w, &cam_h,
                                 &cam_stride);
          }
          // Gene - Dec, 26, 2026: composite optional companion webcam frame into GIF output
          // const auto& comp_bgra = compositor.Composite(
          //     sdata, static_cast<int>(vw), static_cast<int>(vh), src_stride,
          //     recipe, source_ms);
          const auto& comp_bgra = compositor.Composite(
              sdata, static_cast<int>(vw), static_cast<int>(vh), src_stride,
              recipe, source_ms, cam_ptr, cam_w, cam_h, cam_stride);
          comp_copy = comp_bgra;
        }
        buf->Unlock();
        if (!valid_frame || IsCancelled()) continue;

        ComPtr<IWICBitmap> wic_bmp;
        if (FAILED(factory->CreateBitmapFromMemory(
                static_cast<UINT>(out_w), static_cast<UINT>(out_h),
                GUID_WICPixelFormat32bppBGRA, static_cast<UINT>(out_w * 4),
                static_cast<UINT>(comp_copy.size()), comp_copy.data(),
                &wic_bmp)) ||
            !wic_bmp) {
          continue;
        }

        ComPtr<IWICPalette> palette;
        if (FAILED(factory->CreatePalette(&palette)) || !palette) continue;
        if (FAILED(palette->InitializeFromBitmap(wic_bmp.Get(), 256, FALSE))) {
          continue;
        }

        ComPtr<IWICFormatConverter> conv;
        if (FAILED(factory->CreateFormatConverter(&conv)) || !conv) continue;
        if (FAILED(conv->Initialize(
                wic_bmp.Get(), GUID_WICPixelFormat8bppIndexed,
                WICBitmapDitherTypeSpiral8x8, palette.Get(), 0.0,
                WICBitmapPaletteTypeCustom))) {
          continue;
        }

        ComPtr<IWICBitmapFrameEncode> frame_enc;
        ComPtr<IPropertyBag2> props;
        if (FAILED(encoder->CreateNewFrame(&frame_enc, &props)) || !frame_enc) {
          break;
        }
        if (FAILED(frame_enc->Initialize(props.Get()))) break;
        frame_enc->SetSize(static_cast<UINT>(out_w), static_cast<UINT>(out_h));

        ComPtr<IWICMetadataQueryWriter> frame_meta;
        if (SUCCEEDED(frame_enc->GetMetadataQueryWriter(&frame_meta)) &&
            frame_meta) {
          PROPVARIANT delay_var;
          ::PropVariantInit(&delay_var);
          delay_var.vt = VT_UI2;
          delay_var.uiVal = delay_cs;
          frame_meta->SetMetadataByName(L"/grctlext/Delay", &delay_var);
        }

        frame_enc->SetPalette(palette.Get());
        WICPixelFormatGUID idx_fmt = GUID_WICPixelFormat8bppIndexed;
        frame_enc->SetPixelFormat(&idx_fmt);

        if (FAILED(frame_enc->WriteSource(conv.Get(), nullptr)) ||
            FAILED(frame_enc->Commit())) {
          break;
        }

        ++frames_written;
        next_ts = ts + step_100ns;
        double p = static_cast<double>(ts / 10000LL - eff_start_ms) /
                   static_cast<double>(span_ms);
        throttle.Report(p * 0.94);
      }

      if (!IsCancelled() && frames_written > 0 &&
          SUCCEEDED(encoder->Commit())) {
        throttle.Report(1.0, true);
        success = true;
      }
      cam_reader.Reset();
    } while (false);
  }

  if (!success) {
    ::DeleteFileW(recipe.target_path.c_str());
  }
  if (did_mf) ::MFShutdown();
  if (did_com) ::CoUninitialize();
  return success;
}
