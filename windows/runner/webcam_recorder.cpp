// Gene - Dec, 26, 2026: native Windows Media Foundation webcam recorder and draggable preview bubble
#include "webcam_recorder.h"

#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <shlobj.h>
#include <wrl/client.h>

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <utility>

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace {

using Microsoft::WRL::ComPtr;

constexpr wchar_t kWebcamPreviewClassName[] = L"SnipSnapWebcamPreviewBubble";
constexpr int kPreviewDiameterDip = 180;
constexpr int kPreviewInsetDip = 24;

std::string WideToUtf8Local(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  int count = ::WideCharToMultiByte(
      CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()), nullptr, 0,
      nullptr, nullptr);
  if (count <= 0) return std::string();
  std::string utf8(static_cast<size_t>(count), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                        utf8.data(), count, nullptr, nullptr);
  return utf8;
}

void EnsureParentDir(const std::wstring& file_path) {
  const size_t sep = file_path.find_last_of(L"\\/");
  if (sep == std::wstring::npos || sep == 0) return;
  std::wstring dir = file_path.substr(0, sep);
  ::SHCreateDirectoryExW(nullptr, dir.c_str(), nullptr);
}

UINT QueryMonitorDpiLocal(HMONITOR monitor) {
  using GetDpiForMonitorFn = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
  static GetDpiForMonitorFn get_dpi_for_monitor = []() -> GetDpiForMonitorFn {
    HMODULE shcore = ::LoadLibraryW(L"shcore.dll");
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
  HDC dc = ::GetDC(nullptr);
  UINT fallback_dpi =
      dc ? static_cast<UINT>(::GetDeviceCaps(dc, LOGPIXELSX)) : 96U;
  if (dc) ::ReleaseDC(nullptr, dc);
  return (fallback_dpi >= 72U && fallback_dpi <= 480U) ? fallback_dpi : 96U;
}

double DpiToScaleLocal(UINT dpi) {
  return std::clamp(static_cast<double>(dpi) / 96.0, 1.0, 3.0);
}

ComPtr<IMFAttributes> CreateWebcamMfAttributes(bool enable_video_proc,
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

void ReadCameraFormatDimensions(IMFMediaType* mt,
                                UINT32* out_w,
                                UINT32* out_h,
                                INT32* out_stride,
                                UINT32* out_fps_num,
                                UINT32* out_fps_den) {
  if (!mt) return;
  UINT32 w = 0;
  UINT32 h = 0;
  if (SUCCEEDED(::MFGetAttributeSize(mt, MF_MT_FRAME_SIZE, &w, &h)) && w >= 2 &&
      h >= 2) {
    if (out_w) *out_w = w;
    if (out_h) *out_h = h;
    if (out_stride) {
      *out_stride = static_cast<INT32>(w * 4U);
      UINT32 stride_u = 0;
      if (SUCCEEDED(mt->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride_u)) &&
          stride_u != 0) {
        *out_stride = static_cast<INT32>(stride_u);
      }
    }
  }
  if (out_fps_num && out_fps_den) {
    UINT32 fn = 0;
    UINT32 fd = 0;
    if (SUCCEEDED(::MFGetAttributeRatio(mt, MF_MT_FRAME_RATE, &fn, &fd)) &&
        fn > 0 && fd > 0) {
      *out_fps_num = fn;
      *out_fps_den = fd;
    }
  }
}

void SelectPreferredCameraNativeType(IMFSourceReader* reader) {
  if (!reader) return;
  ComPtr<IMFMediaType> best_type;
  int best_score = -1;
  for (DWORD idx = 0; idx < 64; ++idx) {
    ComPtr<IMFMediaType> mt;
    HRESULT hr = reader->GetNativeMediaType(
        static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), idx, &mt);
    if (FAILED(hr) || !mt) break;

    UINT32 w = 0;
    UINT32 h = 0;
    if (FAILED(::MFGetAttributeSize(mt.Get(), MF_MT_FRAME_SIZE, &w, &h)) ||
        w < 320 || h < 240) {
      continue;
    }
    UINT32 fn = 30;
    UINT32 fd = 1;
    if (FAILED(::MFGetAttributeRatio(mt.Get(), MF_MT_FRAME_RATE, &fn, &fd)) ||
        fn == 0 || fd == 0) {
      fn = 30;
      fd = 1;
    }
    double fps = static_cast<double>(fn) / static_cast<double>(fd);
    if (fps < 15.0) continue;

    int score = 0;
    if (w == 1280 && h == 720) {
      score += 500;
    } else if (w <= 1280 && h <= 720) {
      score += 300 - static_cast<int>(std::abs(static_cast<int>(w) - 1280)) / 8;
    } else if (w <= 1920 && h <= 1080) {
      score += 180;
    }
    if (fps >= 29.0) {
      score += 100;
    } else if (fps >= 24.0) {
      score += 60;
    }

    if (score > best_score) {
      best_score = score;
      best_type = mt;
    }
  }
  if (best_type) {
    reader->SetCurrentMediaType(
        static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), nullptr,
        best_type.Get());
  }
}

bool NormalizeRgb32SampleToTopDownBgra(const BYTE* src_data,
                                        DWORD src_len,
                                        UINT32 w,
                                        UINT32 h,
                                        INT32 src_stride,
                                        std::vector<uint8_t>* out_top_down) {
  if (!src_data || !out_top_down || w < 2 || h < 2) return false;
  const UINT32 abs_stride =
      static_cast<UINT32>(src_stride >= 0 ? src_stride : -src_stride);
  const UINT32 min_row = w * 4U;
  if (abs_stride < min_row) return false;
  const uint64_t req_bytes =
      static_cast<uint64_t>(abs_stride) * static_cast<uint64_t>(h);
  if (static_cast<uint64_t>(src_len) < req_bytes) return false;

  const size_t dst_row_bytes = static_cast<size_t>(w) * 4U;
  out_top_down->resize(dst_row_bytes * static_cast<size_t>(h));
  for (UINT32 y = 0; y < h; ++y) {
    const UINT32 sy = (src_stride >= 0) ? y : (h - 1U - y);
    const uint8_t* src_row = src_data + static_cast<size_t>(sy) * abs_stride;
    uint8_t* dst_row = out_top_down->data() + static_cast<size_t>(y) * dst_row_bytes;
    std::memcpy(dst_row, src_row, dst_row_bytes);
    for (UINT32 x = 0; x < w; ++x) {
      dst_row[static_cast<size_t>(x) * 4U + 3U] = 0xFF;
    }
  }
  return true;
}

void WriteTopDownBgraToBottomUpBgrx(const uint8_t* src_bgra,
                                    int src_w,
                                    int src_h,
                                    uint8_t* dst_bottom_up,
                                    int dst_w,
                                    int dst_h) {
  const size_t dst_row_bytes = static_cast<size_t>(dst_w) * 4U;
  if (src_w == dst_w && src_h == dst_h) {
    for (int y = 0; y < dst_h; ++y) {
      const int sy = dst_h - 1 - y;
      const uint8_t* srow = src_bgra + static_cast<size_t>(sy) * dst_row_bytes;
      uint8_t* drow = dst_bottom_up + static_cast<size_t>(y) * dst_row_bytes;
      std::memcpy(drow, srow, dst_row_bytes);
    }
    return;
  }

  const size_t src_row_bytes = static_cast<size_t>(src_w) * 4U;
  for (int y = 0; y < dst_h; ++y) {
    const int top_y = dst_h - 1 - y;
    const int sy = std::clamp((top_y * src_h) / dst_h, 0, src_h - 1);
    const uint8_t* srow = src_bgra + static_cast<size_t>(sy) * src_row_bytes;
    uint8_t* drow = dst_bottom_up + static_cast<size_t>(y) * dst_row_bytes;
    for (int x = 0; x < dst_w; ++x) {
      const int sx = std::clamp((x * src_w) / dst_w, 0, src_w - 1);
      const size_t si = static_cast<size_t>(sx) * 4U;
      const size_t di = static_cast<size_t>(x) * 4U;
      drow[di + 0] = srow[si + 0];
      drow[di + 1] = srow[si + 1];
      drow[di + 2] = srow[si + 2];
      drow[di + 3] = 0xFF;
    }
  }
}

void RegisterPreviewWindowClass() {
  static std::once_flag once;
  std::call_once(once, []() {
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof(wc);
    wc.style = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc = WinWebcamRecorder::PreviewWndProc;
    wc.hInstance = ::GetModuleHandleW(nullptr);
    wc.hCursor = ::LoadCursorW(nullptr, IDC_SIZEALL);
    wc.hbrBackground = nullptr;
    wc.lpszClassName = kWebcamPreviewClassName;
    ::RegisterClassExW(&wc);
  });
}

}  // namespace

std::vector<VideoCaptureDeviceInfo> ListVideoInputDevices() {
  std::vector<VideoCaptureDeviceInfo> devices;

  HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
  HRESULT mf_hr = ::MFStartup(MF_VERSION);
  bool did_mf = SUCCEEDED(mf_hr);

  if (did_mf) {
    do {
      ComPtr<IMFAttributes> attrs;
      if (FAILED(::MFCreateAttributes(&attrs, 1)) || !attrs) break;
      if (FAILED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                                MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID))) {
        break;
      }

      IMFActivate** raw_devices = nullptr;
      UINT32 count = 0;
      if (FAILED(::MFEnumDeviceSources(attrs.Get(), &raw_devices, &count))) {
        break;
      }

      for (UINT32 i = 0; i < count; ++i) {
        ComPtr<IMFActivate> act;
        act.Attach(raw_devices[i]);
        if (!act) continue;

        std::string dev_id;
        LPWSTR raw_sym = nullptr;
        UINT32 sym_len = 0;
        if (SUCCEEDED(act->GetAllocatedString(
                MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK,
                &raw_sym, &sym_len)) &&
            raw_sym) {
          dev_id = WideToUtf8Local(std::wstring(raw_sym, sym_len));
          ::CoTaskMemFree(raw_sym);
        }

        std::string dev_name;
        LPWSTR raw_name = nullptr;
        UINT32 name_len = 0;
        if (SUCCEEDED(act->GetAllocatedString(
                MF_DEVSOURCE_ATTRIBUTE_FRIENDLY_NAME, &raw_name, &name_len)) &&
            raw_name) {
          dev_name = WideToUtf8Local(std::wstring(raw_name, name_len));
          ::CoTaskMemFree(raw_name);
        }

        if (dev_id.empty()) continue;

        VideoCaptureDeviceInfo info;
        info.id = std::move(dev_id);
        info.name = dev_name.empty() ? "Camera" : std::move(dev_name);
        info.is_default = devices.empty();
        devices.push_back(std::move(info));
      }
      if (raw_devices) {
        ::CoTaskMemFree(raw_devices);
        raw_devices = nullptr;
      }
    } while (false);
  }

  if (did_mf) ::MFShutdown();
  if (did_com) ::CoUninitialize();
  return devices;
}

bool CheckCameraAuthorized() {
  HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
  HRESULT mf_hr = ::MFStartup(MF_VERSION);
  bool did_mf = SUCCEEDED(mf_hr);

  bool authorized = true;
  if (did_mf) {
    do {
      ComPtr<IMFAttributes> attrs;
      if (FAILED(::MFCreateAttributes(&attrs, 1)) || !attrs) break;
      if (FAILED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                                MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID))) {
        break;
      }

      IMFActivate** raw_devices = nullptr;
      UINT32 count = 0;
      HRESULT enum_hr = ::MFEnumDeviceSources(attrs.Get(), &raw_devices, &count);
      if (enum_hr == E_ACCESSDENIED) {
        if (raw_devices) ::CoTaskMemFree(raw_devices);
        authorized = false;
        break;
      }
      if (FAILED(enum_hr) || count == 0 || !raw_devices) {
        if (raw_devices) ::CoTaskMemFree(raw_devices);
        break;
      }

      ComPtr<IMFActivate> first_act;
      for (UINT32 i = 0; i < count; ++i) {
        ComPtr<IMFActivate> act;
        act.Attach(raw_devices[i]);
        if (!first_act && act) {
          first_act = act;
        }
      }
      ::CoTaskMemFree(raw_devices);
      raw_devices = nullptr;

      if (first_act) {
        ComPtr<IMFMediaSource> source;
        HRESULT act_hr = first_act->ActivateObject(IID_PPV_ARGS(&source));
        if (act_hr == E_ACCESSDENIED) {
          authorized = false;
          break;
        }
        if (SUCCEEDED(act_hr) && source) {
          ComPtr<IMFSourceReader> reader;
          HRESULT rhr = ::MFCreateSourceReaderFromMediaSource(source.Get(),
                                                             nullptr, &reader);
          if (rhr == E_ACCESSDENIED) {
            authorized = false;
          }
          reader.Reset();
          source->Shutdown();
        }
      }
    } while (false);
  }

  if (did_mf) ::MFShutdown();
  if (did_com) ::CoUninitialize();
  return authorized;
}

WinWebcamRecorder::~WinWebcamRecorder() {
  Stop(true);
}

bool WinWebcamRecorder::IsRunning() const {
  return active_.load(std::memory_order_acquire);
}

bool WinWebcamRecorder::Start(const std::wstring& target_path,
                              const std::string& device_id,
                              bool mirrored,
                              RECT anchor_monitor_rect,
                              ElapsedMsProvider elapsed_ms_provider) {
  std::lock_guard<std::mutex> lock(lifecycle_mutex_);
  if (active_.load(std::memory_order_acquire) || worker_.joinable() ||
      preview_thread_.joinable()) {
    return false;
  }
  if (target_path.empty() || !elapsed_ms_provider) {
    return false;
  }

  target_path_ = target_path;
  device_id_ = device_id;
  mirrored_ = mirrored;
  anchor_monitor_rect_ = anchor_monitor_rect;
  elapsed_ms_provider_ = std::move(elapsed_ms_provider);

  EnsureParentDir(target_path_);
  ::DeleteFileW(target_path_.c_str());

  stop_requested_.store(false, std::memory_order_release);
  cancelled_.store(false, std::memory_order_release);
  wrote_valid_video_.store(false, std::memory_order_release);
  frames_written_.store(0, std::memory_order_release);

  {
    std::lock_guard<std::mutex> ilock(init_mutex_);
    init_done_ = false;
    init_ok_ = false;
  }
  {
    std::lock_guard<std::mutex> plock(preview_frame_mutex_);
    preview_bgra_.clear();
    preview_w_ = 0;
    preview_h_ = 0;
  }

  active_.store(true, std::memory_order_release);
  worker_ = std::thread(&WinWebcamRecorder::WorkerMain, this);

  {
    std::unique_lock<std::mutex> ilock(init_mutex_);
    init_cv_.wait(ilock, [this]() { return init_done_; });
    if (!init_ok_) {
      ilock.unlock();
      if (worker_.joinable()) worker_.join();
      active_.store(false, std::memory_order_release);
      ::DeleteFileW(target_path_.c_str());
      return false;
    }
  }

  {
    std::lock_guard<std::mutex> hlock(preview_hwnd_mutex_);
    preview_hwnd_ = nullptr;
    preview_start_done_ = false;
  }
  preview_thread_ =
      std::thread(&WinWebcamRecorder::PreviewThreadMain, this,
                  anchor_monitor_rect_);
  {
    std::unique_lock<std::mutex> hlock(preview_hwnd_mutex_);
    preview_hwnd_cv_.wait(hlock, [this]() { return preview_start_done_; });
  }

  return true;
}

std::wstring WinWebcamRecorder::Stop(bool cancel) {
  std::lock_guard<std::mutex> lock(lifecycle_mutex_);
  if (!active_.load(std::memory_order_acquire) && !worker_.joinable() &&
      !preview_thread_.joinable()) {
    return std::wstring();
  }

  stop_requested_.store(true, std::memory_order_release);
  if (cancel) {
    cancelled_.store(true, std::memory_order_release);
  }

  HWND hwnd_to_close = nullptr;
  {
    std::lock_guard<std::mutex> hlock(preview_hwnd_mutex_);
    hwnd_to_close = preview_hwnd_;
  }
  if (hwnd_to_close && ::IsWindow(hwnd_to_close)) {
    ::PostMessageW(hwnd_to_close, WM_CLOSE, 0, 0);
  }

  if (preview_thread_.joinable()) {
    preview_thread_.join();
  }
  if (worker_.joinable()) {
    worker_.join();
  }
  active_.store(false, std::memory_order_release);

  const bool valid = !cancel && !cancelled_.load(std::memory_order_acquire) &&
                     wrote_valid_video_.load(std::memory_order_acquire) &&
                     frames_written_.load(std::memory_order_acquire) > 0 &&
                     ::GetFileAttributesW(target_path_.c_str()) !=
                         INVALID_FILE_ATTRIBUTES;
  if (!valid) {
    if (!target_path_.empty()) {
      ::DeleteFileW(target_path_.c_str());
    }
    return std::wstring();
  }
  return target_path_;
}

void WinWebcamRecorder::WorkerMain() {
  HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
  HRESULT mf_hr = ::MFStartup(MF_VERSION);
  bool did_mf = SUCCEEDED(mf_hr);

  auto notify_init = [this](bool ok) {
    {
      std::lock_guard<std::mutex> ilock(init_mutex_);
      if (!init_done_) {
        init_ok_ = ok;
        init_done_ = true;
      }
    }
    init_cv_.notify_all();
  };

  if (did_mf) {
    do {
      ComPtr<IMFAttributes> enum_attrs;
      if (FAILED(::MFCreateAttributes(&enum_attrs, 1)) || !enum_attrs) {
        notify_init(false);
        break;
      }
      if (FAILED(enum_attrs->SetGUID(
              MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
              MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID))) {
        notify_init(false);
        break;
      }

      IMFActivate** raw_devices = nullptr;
      UINT32 count = 0;
      if (FAILED(::MFEnumDeviceSources(enum_attrs.Get(), &raw_devices,
                                       &count)) ||
          count == 0 || !raw_devices) {
        if (raw_devices) ::CoTaskMemFree(raw_devices);
        notify_init(false);
        break;
      }

      ComPtr<IMFActivate> selected_act;
      for (UINT32 i = 0; i < count; ++i) {
        ComPtr<IMFActivate> act;
        act.Attach(raw_devices[i]);
        if (!act) continue;
        if (!selected_act) {
          selected_act = act;
        }
        if (!device_id_.empty()) {
          LPWSTR raw_sym = nullptr;
          UINT32 sym_len = 0;
          if (SUCCEEDED(act->GetAllocatedString(
                  MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK,
                  &raw_sym, &sym_len)) &&
              raw_sym) {
            std::string sym_u8 =
                WideToUtf8Local(std::wstring(raw_sym, sym_len));
            ::CoTaskMemFree(raw_sym);
            if (sym_u8 == device_id_) {
              selected_act = act;
            }
          }
        }
      }
      ::CoTaskMemFree(raw_devices);
      raw_devices = nullptr;

      if (!selected_act) {
        notify_init(false);
        break;
      }

      ComPtr<IMFMediaSource> media_source;
      if (FAILED(selected_act->ActivateObject(IID_PPV_ARGS(&media_source))) ||
          !media_source) {
        notify_init(false);
        break;
      }

      ComPtr<IMFSourceReader> reader;
      auto hw_reader_attrs = CreateWebcamMfAttributes(true, true);
      if (FAILED(::MFCreateSourceReaderFromMediaSource(
              media_source.Get(), hw_reader_attrs.Get(), &reader)) ||
          !reader) {
        auto sw_reader_attrs = CreateWebcamMfAttributes(true, false);
        if (FAILED(::MFCreateSourceReaderFromMediaSource(
                media_source.Get(), sw_reader_attrs.Get(), &reader)) ||
            !reader) {
          media_source->Shutdown();
          notify_init(false);
          break;
        }
      }

      SelectPreferredCameraNativeType(reader.Get());

      ComPtr<IMFMediaType> rgb_type;
      ::MFCreateMediaType(&rgb_type);
      if (!rgb_type) {
        reader.Reset();
        media_source->Shutdown();
        notify_init(false);
        break;
      }
      rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
      if (FAILED(reader->SetCurrentMediaType(
              static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), nullptr,
              rgb_type.Get()))) {
        reader.Reset();
        media_source->Shutdown();
        notify_init(false);
        break;
      }

      UINT32 cam_w = 0;
      UINT32 cam_h = 0;
      INT32 cam_stride = 0;
      UINT32 fps_num = 30;
      UINT32 fps_den = 1;
      ComPtr<IMFMediaType> actual_mt;
      if (SUCCEEDED(reader->GetCurrentMediaType(
              static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
              &actual_mt)) &&
          actual_mt) {
        ReadCameraFormatDimensions(actual_mt.Get(), &cam_w, &cam_h, &cam_stride,
                                   &fps_num, &fps_den);
      }
      if (cam_w < 2 || cam_h < 2) {
        reader.Reset();
        media_source->Shutdown();
        notify_init(false);
        break;
      }

      const int out_w = (std::max)(2, static_cast<int>(cam_w) & ~1);
      const int out_h = (std::max)(2, static_cast<int>(cam_h) & ~1);

      ComPtr<IMFSinkWriter> writer;
      auto hw_writer_attrs = CreateWebcamMfAttributes(false, true);
      if (FAILED(::MFCreateSinkWriterFromURL(target_path_.c_str(), nullptr,
                                             hw_writer_attrs.Get(), &writer)) ||
          !writer) {
        if (FAILED(::MFCreateSinkWriterFromURL(target_path_.c_str(), nullptr,
                                               nullptr, &writer)) ||
            !writer) {
          reader.Reset();
          media_source->Shutdown();
          notify_init(false);
          break;
        }
      }

      DWORD out_v_idx = 0;
      ComPtr<IMFMediaType> v_out;
      ::MFCreateMediaType(&v_out);
      if (!v_out) {
        writer.Reset();
        reader.Reset();
        media_source->Shutdown();
        notify_init(false);
        break;
      }
      v_out->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      v_out->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264);
      v_out->SetUINT32(
          MF_MT_AVG_BITRATE,
          static_cast<UINT32>(std::clamp<UINT64>(
              static_cast<UINT64>(out_w) * static_cast<UINT64>(out_h) * 4ULL,
              1500000ULL, 12000000ULL)));
      v_out->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
      ::MFSetAttributeSize(v_out.Get(), MF_MT_FRAME_SIZE,
                           static_cast<UINT32>(out_w),
                           static_cast<UINT32>(out_h));
      ::MFSetAttributeRatio(v_out.Get(), MF_MT_FRAME_RATE, fps_num, fps_den);
      ::MFSetAttributeRatio(v_out.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
      if (FAILED(writer->AddStream(v_out.Get(), &out_v_idx))) {
        writer.Reset();
        reader.Reset();
        media_source->Shutdown();
        notify_init(false);
        break;
      }

      ComPtr<IMFMediaType> v_in;
      ::MFCreateMediaType(&v_in);
      if (!v_in) {
        writer.Reset();
        reader.Reset();
        media_source->Shutdown();
        notify_init(false);
        break;
      }
      v_in->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      v_in->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
      v_in->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
      ::MFSetAttributeSize(v_in.Get(), MF_MT_FRAME_SIZE,
                           static_cast<UINT32>(out_w),
                           static_cast<UINT32>(out_h));
      ::MFSetAttributeRatio(v_in.Get(), MF_MT_FRAME_RATE, fps_num, fps_den);
      ::MFSetAttributeRatio(v_in.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
      if (FAILED(writer->SetInputMediaType(out_v_idx, v_in.Get(), nullptr)) ||
          FAILED(writer->BeginWriting())) {
        writer.Reset();
        reader.Reset();
        media_source->Shutdown();
        notify_init(false);
        break;
      }

      notify_init(true);

      const int64_t frame_dur_100ns = (std::max<int64_t>)(
          10000LL, (static_cast<int64_t>(fps_den) * 10000000LL) /
                       static_cast<int64_t>((std::max<UINT32>)(1U, fps_num)));
      const DWORD out_bytes =
          static_cast<DWORD>(out_w) * static_cast<DWORD>(out_h) * 4U;

      int64_t last_pts_100ns = -1;
      int64_t written = 0;
      std::vector<uint8_t> top_down_bgra;

      while (!stop_requested_.load(std::memory_order_acquire)) {
        DWORD flags = 0;
        LONGLONG sample_ts = 0;
        ComPtr<IMFSample> sample;
        HRESULT rhr = reader->ReadSample(
            static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0, nullptr,
            &flags, &sample_ts, &sample);
        if (FAILED(rhr)) break;
        if (stop_requested_.load(std::memory_order_acquire)) break;

        if (flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) {
          ComPtr<IMFMediaType> cur_mt;
          if (SUCCEEDED(reader->GetCurrentMediaType(
                  static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                  &cur_mt)) &&
              cur_mt) {
            ReadCameraFormatDimensions(cur_mt.Get(), &cam_w, &cam_h,
                                       &cam_stride, nullptr, nullptr);
          }
        }

        if (flags & MF_SOURCE_READERF_ENDOFSTREAM) break;
        if (!sample) continue;

        ComPtr<IMFMediaBuffer> src_buf;
        if (FAILED(sample->ConvertToContiguousBuffer(&src_buf)) || !src_buf) {
          continue;
        }
        BYTE* sdata = nullptr;
        DWORD slen = 0;
        if (FAILED(src_buf->Lock(&sdata, nullptr, &slen))) continue;

        bool decoded = NormalizeRgb32SampleToTopDownBgra(
            sdata, slen, cam_w, cam_h, cam_stride, &top_down_bgra);
        src_buf->Unlock();
        if (!decoded) continue;

        PushPreviewFrame(top_down_bgra.data(), static_cast<int>(cam_w),
                         static_cast<int>(cam_h));

        const int64_t elapsed_ms = elapsed_ms_provider_();
        if (elapsed_ms < 0) {
          continue;
        }

        ComPtr<IMFMediaBuffer> dst_buf;
        if (FAILED(::MFCreateMemoryBuffer(out_bytes, &dst_buf)) || !dst_buf) {
          continue;
        }
        BYTE* ddata = nullptr;
        if (FAILED(dst_buf->Lock(&ddata, nullptr, nullptr))) {
          continue;
        }
        WriteTopDownBgraToBottomUpBgrx(top_down_bgra.data(),
                                       static_cast<int>(cam_w),
                                       static_cast<int>(cam_h), ddata, out_w,
                                       out_h);
        dst_buf->Unlock();
        dst_buf->SetCurrentLength(out_bytes);

        ComPtr<IMFSample> out_sample;
        if (SUCCEEDED(::MFCreateSample(&out_sample)) && out_sample) {
          int64_t pts_100ns = elapsed_ms * 10000LL;
          if (written > 0 && pts_100ns <= last_pts_100ns) {
            pts_100ns = last_pts_100ns + 10000LL;
          }
          last_pts_100ns = pts_100ns;
          out_sample->AddBuffer(dst_buf.Get());
          out_sample->SetSampleTime(pts_100ns);
          out_sample->SetSampleDuration(frame_dur_100ns);
          if (SUCCEEDED(writer->WriteSample(out_v_idx, out_sample.Get()))) {
            ++written;
            frames_written_.store(written, std::memory_order_release);
          }
        }
      }

      if (!cancelled_.load(std::memory_order_acquire) && written > 0) {
        if (SUCCEEDED(writer->Finalize())) {
          wrote_valid_video_.store(true, std::memory_order_release);
        }
      }

      writer.Reset();
      reader.Reset();
      media_source->Shutdown();
      media_source.Reset();
    } while (false);
  }

  notify_init(false);
  if (did_mf) ::MFShutdown();
  if (did_com) ::CoUninitialize();
}

void WinWebcamRecorder::PushPreviewFrame(const uint8_t* top_down_bgra,
                                         int width,
                                         int height) {
  if (!top_down_bgra || width < 2 || height < 2 ||
      stop_requested_.load(std::memory_order_acquire)) {
    return;
  }
  const size_t bytes =
      static_cast<size_t>(width) * static_cast<size_t>(height) * 4U;
  {
    std::lock_guard<std::mutex> lock(preview_frame_mutex_);
    preview_bgra_.resize(bytes);
    std::memcpy(preview_bgra_.data(), top_down_bgra, bytes);
    preview_w_ = width;
    preview_h_ = height;
  }

  HWND hwnd = nullptr;
  {
    std::lock_guard<std::mutex> hlock(preview_hwnd_mutex_);
    hwnd = preview_hwnd_;
  }
  if (hwnd && ::IsWindow(hwnd)) {
    ::InvalidateRect(hwnd, nullptr, FALSE);
  }
}

void WinWebcamRecorder::PreviewThreadMain(RECT anchor_monitor_rect) {
  RegisterPreviewWindowClass();

  HMONITOR mon =
      ::MonitorFromRect(&anchor_monitor_rect, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi = {};
  mi.cbSize = sizeof(mi);
  RECT work_rc = anchor_monitor_rect;
  if (mon && ::GetMonitorInfoW(mon, &mi)) {
    work_rc = mi.rcWork;
  }

  preview_dpi_scale_ = DpiToScaleLocal(QueryMonitorDpiLocal(mon));
  const int diameter_px = (std::max)(
      60, static_cast<int>(std::lround(kPreviewDiameterDip *
                                       preview_dpi_scale_)));
  const int inset_px = (std::max)(
      8, static_cast<int>(std::lround(kPreviewInsetDip * preview_dpi_scale_)));

  const int min_x = static_cast<int>(work_rc.left);
  const int min_y = static_cast<int>(work_rc.top);
  const int max_x = (std::max)(min_x, static_cast<int>(work_rc.right) - diameter_px);
  const int max_y = (std::max)(min_y, static_cast<int>(work_rc.bottom) - diameter_px);
  const int win_x = std::clamp(min_x + inset_px, min_x, max_x);
  const int win_y =
      std::clamp(static_cast<int>(work_rc.bottom) - inset_px - diameter_px,
                 min_y, max_y);

  HWND hwnd = ::CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
      kWebcamPreviewClassName, L"", WS_POPUP, win_x, win_y, diameter_px,
      diameter_px, nullptr, nullptr, ::GetModuleHandleW(nullptr), this);

  if (hwnd) {
    ::SetWindowDisplayAffinity(hwnd, WDA_EXCLUDEFROMCAPTURE);
    HRGN hrgn = ::CreateEllipticRgn(0, 0, diameter_px, diameter_px);
    if (hrgn) {
      if (::SetWindowRgn(hwnd, hrgn, TRUE) == 0) {
        ::DeleteObject(hrgn);
      }
    }
    ::ShowWindow(hwnd, SW_SHOWNOACTIVATE);
    ::UpdateWindow(hwnd);
  }

  {
    std::lock_guard<std::mutex> hlock(preview_hwnd_mutex_);
    preview_hwnd_ = hwnd;
    preview_start_done_ = true;
  }
  preview_hwnd_cv_.notify_all();

  if (!hwnd) return;

  if (stop_requested_.load(std::memory_order_acquire)) {
    ::DestroyWindow(hwnd);
  }

  MSG msg = {};
  while (::GetMessageW(&msg, nullptr, 0, 0) > 0) {
    ::TranslateMessage(&msg);
    ::DispatchMessageW(&msg);
  }

  {
    std::lock_guard<std::mutex> hlock(preview_hwnd_mutex_);
    preview_hwnd_ = nullptr;
  }
  ReleasePreviewGdi();
}

void WinWebcamRecorder::ReleasePreviewGdi() {
  if (preview_mem_dc_ && preview_old_bmp_) {
    ::SelectObject(preview_mem_dc_, preview_old_bmp_);
    preview_old_bmp_ = nullptr;
  }
  if (preview_dib_) {
    ::DeleteObject(preview_dib_);
    preview_dib_ = nullptr;
  }
  if (preview_mem_dc_) {
    ::DeleteDC(preview_mem_dc_);
    preview_mem_dc_ = nullptr;
  }
  preview_dib_bits_ = nullptr;
  preview_dib_w_ = 0;
  preview_dib_h_ = 0;
}

void WinWebcamRecorder::PaintPreview(HWND hwnd, HDC hdc) {
  RECT rc = {};
  if (!::GetClientRect(hwnd, &rc)) return;
  const int cw = static_cast<int>(rc.right - rc.left);
  const int ch = static_cast<int>(rc.bottom - rc.top);
  if (cw <= 0 || ch <= 0) return;

  if (!preview_mem_dc_ || !preview_dib_ || preview_dib_w_ != cw ||
      preview_dib_h_ != ch) {
    ReleasePreviewGdi();
    preview_mem_dc_ = ::CreateCompatibleDC(hdc);
    if (!preview_mem_dc_) return;

    BITMAPINFO bmi = {};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = cw;
    bmi.bmiHeader.biHeight = -ch;
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* raw_bits = nullptr;
    preview_dib_ =
        ::CreateDIBSection(preview_mem_dc_, &bmi, DIB_RGB_COLORS, &raw_bits,
                           nullptr, 0);
    if (!preview_dib_ || !raw_bits) {
      ReleasePreviewGdi();
      return;
    }
    preview_old_bmp_ = ::SelectObject(preview_mem_dc_, preview_dib_);
    preview_dib_bits_ = static_cast<uint8_t*>(raw_bits);
    preview_dib_w_ = cw;
    preview_dib_h_ = ch;
  }

  std::vector<uint8_t> frame_copy;
  int src_w = 0;
  int src_h = 0;
  {
    std::lock_guard<std::mutex> lock(preview_frame_mutex_);
    if (!preview_bgra_.empty() && preview_w_ > 0 && preview_h_ > 0) {
      frame_copy = preview_bgra_;
      src_w = preview_w_;
      src_h = preview_h_;
    }
  }

  if (frame_copy.empty()) {
    const size_t pixel_count = static_cast<size_t>(cw) * static_cast<size_t>(ch);
    for (size_t i = 0; i < pixel_count; ++i) {
      preview_dib_bits_[i * 4U + 0U] = 18;
      preview_dib_bits_[i * 4U + 1U] = 15;
      preview_dib_bits_[i * 4U + 2U] = 15;
      preview_dib_bits_[i * 4U + 3U] = 255;
    }
  } else {
    const int crop_side = (std::min)(src_w, src_h);
    const int crop_x = (src_w - crop_side) / 2;
    const int crop_y = (src_h - crop_side) / 2;
    const size_t crop_row_bytes = static_cast<size_t>(crop_side) * 4U;
    preview_crop_scratch_.resize(crop_row_bytes * static_cast<size_t>(crop_side));

    const size_t src_row_bytes = static_cast<size_t>(src_w) * 4U;
    for (int y = 0; y < crop_side; ++y) {
      const uint8_t* srow =
          frame_copy.data() + static_cast<size_t>(crop_y + y) * src_row_bytes;
      uint8_t* drow =
          preview_crop_scratch_.data() + static_cast<size_t>(y) * crop_row_bytes;
      if (!mirrored_) {
        std::memcpy(drow, srow + static_cast<size_t>(crop_x) * 4U,
                    crop_row_bytes);
      } else {
        for (int x = 0; x < crop_side; ++x) {
          const int sx = crop_x + (crop_side - 1 - x);
          const size_t si = static_cast<size_t>(sx) * 4U;
          const size_t di = static_cast<size_t>(x) * 4U;
          drow[di + 0U] = srow[si + 0U];
          drow[di + 1U] = srow[si + 1U];
          drow[di + 2U] = srow[si + 2U];
          drow[di + 3U] = 0xFF;
        }
      }
    }

    BITMAPINFO src_bmi = {};
    src_bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    src_bmi.bmiHeader.biWidth = crop_side;
    src_bmi.bmiHeader.biHeight = -crop_side;
    src_bmi.bmiHeader.biPlanes = 1;
    src_bmi.bmiHeader.biBitCount = 32;
    src_bmi.bmiHeader.biCompression = BI_RGB;

    ::SetStretchBltMode(preview_mem_dc_, HALFTONE);
    ::SetBrushOrgEx(preview_mem_dc_, 0, 0, nullptr);
    ::StretchDIBits(preview_mem_dc_, 0, 0, cw, ch, 0, 0, crop_side, crop_side,
                    preview_crop_scratch_.data(), &src_bmi, DIB_RGB_COLORS,
                    SRCCOPY);
  }

  const int rim_px =
      (std::max)(2, static_cast<int>(std::lround(2.0 * preview_dpi_scale_)));
  HPEN rim_pen = ::CreatePen(PS_SOLID, rim_px, RGB(230, 230, 230));
  if (rim_pen) {
    HGDIOBJ old_pen = ::SelectObject(preview_mem_dc_, rim_pen);
    HGDIOBJ old_brush =
        ::SelectObject(preview_mem_dc_, ::GetStockObject(HOLLOW_BRUSH));
    const int inset = rim_px / 2;
    ::Ellipse(preview_mem_dc_, inset, inset, cw - inset, ch - inset);
    ::SelectObject(preview_mem_dc_, old_brush);
    ::SelectObject(preview_mem_dc_, old_pen);
    ::DeleteObject(rim_pen);
  }

  ::BitBlt(hdc, 0, 0, cw, ch, preview_mem_dc_, 0, 0, SRCCOPY);
}

LRESULT CALLBACK WinWebcamRecorder::PreviewWndProc(HWND hwnd,
                                                   UINT msg,
                                                   WPARAM wparam,
                                                   LPARAM lparam) {
  if (msg == WM_NCCREATE) {
    const auto* cs = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    if (cs && cs->lpCreateParams) {
      ::SetWindowLongPtrW(
          hwnd, GWLP_USERDATA,
          reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    }
    return TRUE;
  }

  auto* self = reinterpret_cast<WinWebcamRecorder*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));

  switch (msg) {
    case WM_ERASEBKGND:
      return 1;

    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;

    case WM_NCHITTEST:
      return HTCAPTION;

    case WM_PAINT: {
      PAINTSTRUCT ps = {};
      HDC hdc = ::BeginPaint(hwnd, &ps);
      if (hdc && self) {
        self->PaintPreview(hwnd, hdc);
      }
      ::EndPaint(hwnd, &ps);
      return 0;
    }

    case WM_CLOSE:
      ::DestroyWindow(hwnd);
      return 0;

    case WM_DESTROY:
      if (self) {
        self->ReleasePreviewGdi();
      }
      ::PostQuitMessage(0);
      return 0;

    default:
      return ::DefWindowProcW(hwnd, msg, wparam, lparam);
  }
}
