// Gene - Dec, 26, 2026: extracted Windows Media Foundation video editing and PixelBufferTexture player from capture_handler.cpp
#include "win_video_player.h"
#include "win_screen_recorder.h"

#include <windows.h>
#include <wincodec.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <mferror.h>
#include <propsys.h>
#include <mmreg.h>
#include <mmdeviceapi.h>
#include <audioclient.h>
#include <wrl/client.h>

#include <flutter/texture_registrar.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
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

#include "snipsnap_core.h"

namespace snipsnap_win {

using Microsoft::WRL::ComPtr;

bool ExtractVideoFrameAtMs(const std::wstring& video_path, int64_t timestamp_ms,
                           const std::wstring& out_png_path) {
  ::MFStartup(MF_VERSION);
  bool ok = false;
  do {
    ComPtr<IMFSourceReader> reader;
    auto hw_attrs = CreateHardwareMfAttributes(true);
    HRESULT hr = ::MFCreateSourceReaderFromURL(video_path.c_str(),
                                               hw_attrs.Get(), &reader);
    if (FAILED(hr) || !reader) {
      hr = ::MFCreateSourceReaderFromURL(video_path.c_str(), nullptr, &reader);
    }
    if (FAILED(hr) || !reader) {
      break;
    }

    ComPtr<IMFMediaType> rgb_type;
    ::MFCreateMediaType(&rgb_type);
    rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
    hr = reader->SetCurrentMediaType(
        static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), nullptr,
        rgb_type.Get());
    if (FAILED(hr)) {
      break;
    }

    const int64_t target_100ns =
        (std::max)(int64_t{0}, timestamp_ms) * 10000LL;
    PROPVARIANT var;
    ::PropVariantInit(&var);
    var.vt = VT_I8;
    var.hVal.QuadPart = target_100ns;
    reader->SetCurrentPosition(GUID_NULL, var);
    ::PropVariantClear(&var);

    ComPtr<IMFMediaType> actual_type;
    reader->GetCurrentMediaType(
        static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), &actual_type);
    UINT32 w = 0, h = 0;
    INT32 src_stride = 0;
    if (actual_type) {
      ::MFGetAttributeSize(actual_type.Get(), MF_MT_FRAME_SIZE, &w, &h);
      src_stride = static_cast<INT32>(w * 4);
      UINT32 stride_u = 0;
      if (SUCCEEDED(actual_type->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride_u)) &&
          stride_u != 0) {
        src_stride = static_cast<INT32>(stride_u);
      }
    }

    ComPtr<IMFSample> best_sample;
    for (int attempt = 0; attempt < 600; ++attempt) {
      DWORD flags = 0;
      LONGLONG ts = 0;
      ComPtr<IMFSample> sample;
      hr = reader->ReadSample(
          static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0, nullptr,
          &flags, &ts, &sample);
      if (FAILED(hr) || (flags & MF_SOURCE_READERF_ENDOFSTREAM)) break;
      if (!sample) continue;
      best_sample = sample;
      if (ts >= target_100ns - 200000LL) {
        break;
      }
    }

    if (best_sample) {
      ComPtr<IMFMediaBuffer> buf;
      if (SUCCEEDED(best_sample->ConvertToContiguousBuffer(&buf))) {
        BYTE* data = nullptr;
        DWORD len = 0;
        if (SUCCEEDED(buf->Lock(&data, nullptr, &len))) {
          UINT32 abs_stride =
              static_cast<UINT32>(src_stride >= 0 ? src_stride : -src_stride);
          if (w > 0 && h > 0 && len >= abs_stride * h) {
            size_t row_bytes = static_cast<size_t>(w) * 4;
            std::vector<uint8_t> top_down(row_bytes * h);
            for (UINT32 y = 0; y < h; ++y) {
              UINT32 sy = (src_stride >= 0) ? y : (h - 1 - y);
              const uint8_t* src_row =
                  data + static_cast<size_t>(sy) * abs_stride;
              uint8_t* dst_row =
                  top_down.data() + static_cast<size_t>(y) * row_bytes;
              std::memcpy(dst_row, src_row, row_bytes);
              for (UINT32 x = 0; x < w; ++x) {
                dst_row[x * 4 + 3] = 0xFF;
              }
            }
            ok = SaveBgraToPngFile(top_down.data(), static_cast<int>(w),
                                   static_cast<int>(h),
                                   static_cast<int>(row_bytes), out_png_path);
          }
          buf->Unlock();
        }
      }
    }
  } while (false);

  ::MFShutdown();
  return ok;
}

bool ExportVideoAsGifWic(const std::wstring& video_path,
                         const std::wstring& target_path, int64_t start_ms,
                         int64_t end_ms, int fps, int max_width) {
  if (video_path.empty() || target_path.empty()) return false;

  HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
  ::MFStartup(MF_VERSION);

  bool success = false;
  int frames_written = 0;

  do {
    ComPtr<IMFSourceReader> reader;
    if (FAILED(::MFCreateSourceReaderFromURL(video_path.c_str(), nullptr,
                                             &reader)) ||
        !reader) {
      break;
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
              static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION,
              &dur_var))) {
        if (dur_var.vt == VT_UI8) {
          total_ms = static_cast<int64_t>(dur_var.uhVal.QuadPart / 10000ULL);
        } else if (dur_var.vt == VT_I8) {
          total_ms = dur_var.hVal.QuadPart / 10000LL;
        }
        ::PropVariantClear(&dur_var);
      }
    }

    int64_t eff_start = (std::max)(int64_t{0}, start_ms);
    int64_t eff_end = (end_ms > eff_start) ? end_ms : total_ms;
    if (total_ms > 0) eff_end = (std::min)(eff_end, total_ms);
    if (eff_end <= eff_start) eff_end = eff_start + 500;

    int target_max_w = (max_width > 0) ? max_width : 720;
    int out_w = static_cast<int>(vw);
    int out_h = static_cast<int>(vh);
    if (out_w > target_max_w) {
      out_h = (std::max)(
          2, static_cast<int>((static_cast<int64_t>(out_h) * target_max_w) /
                              out_w));
      out_w = target_max_w;
    }

    int clamped_fps = std::clamp(fps, 5, 25);
    int64_t step_ms =
        (std::max)(int64_t{40}, static_cast<int64_t>(1000 / clamped_fps));
    int64_t step_100ns = step_ms * 10000LL;
    USHORT delay_cs =
        static_cast<USHORT>((std::max)(int64_t{2}, (step_ms + 5) / 10));

    ComPtr<IWICImagingFactory> factory;
    if (FAILED(::CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                  CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(&factory))) ||
        !factory) {
      break;
    }

    ComPtr<IWICStream> wic_stream;
    if (FAILED(factory->CreateStream(&wic_stream)) || !wic_stream) break;
    if (FAILED(wic_stream->InitializeFromFilename(target_path.c_str(),
                                                  GENERIC_WRITE))) {
      break;
    }

    ComPtr<IWICBitmapEncoder> encoder;
    if (FAILED(factory->CreateEncoder(GUID_ContainerFormatGif, nullptr,
                                      &encoder)) ||
        !encoder) {
      break;
    }
    if (FAILED(encoder->Initialize(wic_stream.Get(), WICBitmapEncoderNoCache))) {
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

    PROPVARIANT seek_var;
    ::PropVariantInit(&seek_var);
    seek_var.vt = VT_I8;
    seek_var.hVal.QuadPart = eff_start * 10000LL;
    reader->SetCurrentPosition(GUID_NULL, seek_var);
    ::PropVariantClear(&seek_var);

    int64_t next_ts = eff_start * 10000LL;
    int64_t end_ts = eff_end * 10000LL;
    std::vector<uint8_t> scaled_bgra(static_cast<size_t>(out_w) *
                                     static_cast<size_t>(out_h) * 4);
    UINT32 abs_stride =
        static_cast<UINT32>(src_stride >= 0 ? src_stride : -src_stride);

    while (frames_written < 300) {
      DWORD flags = 0;
      LONGLONG ts = 0;
      ComPtr<IMFSample> sample;
      HRESULT rhr = reader->ReadSample(
          static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0, nullptr,
          &flags, &ts, &sample);
      if (FAILED(rhr) || (flags & MF_SOURCE_READERF_ENDOFSTREAM)) break;
      if (!sample) continue;
      if (ts > end_ts) break;
      if (ts < next_ts) continue;

      ComPtr<IMFMediaBuffer> buf;
      if (FAILED(sample->ConvertToContiguousBuffer(&buf))) continue;
      BYTE* sdata = nullptr;
      DWORD slen = 0;
      if (FAILED(buf->Lock(&sdata, nullptr, &slen))) continue;

      bool frame_ready = (slen >= abs_stride * vh);
      if (frame_ready) {
        for (int y = 0; y < out_h; ++y) {
          int src_y = (out_h == static_cast<int>(vh))
                          ? y
                          : static_cast<int>(
                                (static_cast<int64_t>(y) * vh) / out_h);
          int mem_y =
              (src_stride >= 0) ? src_y : (static_cast<int>(vh) - 1 - src_y);
          const uint8_t* src_row =
              sdata + static_cast<size_t>(mem_y) * abs_stride;
          uint8_t* dst_row = scaled_bgra.data() +
                             static_cast<size_t>(y) * static_cast<size_t>(out_w) * 4;
          for (int x = 0; x < out_w; ++x) {
            int src_x = (out_w == static_cast<int>(vw))
                            ? x
                            : static_cast<int>(
                                  (static_cast<int64_t>(x) * vw) / out_w);
            dst_row[x * 4 + 0] = src_row[src_x * 4 + 0];
            dst_row[x * 4 + 1] = src_row[src_x * 4 + 1];
            dst_row[x * 4 + 2] = src_row[src_x * 4 + 2];
            dst_row[x * 4 + 3] = 0xFF;
          }
        }
      }
      buf->Unlock();
      if (!frame_ready) continue;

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

      ComPtr<IWICBitmap> wic_bmp;
      if (FAILED(factory->CreateBitmapFromMemory(
              static_cast<UINT>(out_w), static_cast<UINT>(out_h),
              GUID_WICPixelFormat32bppBGRA, static_cast<UINT>(out_w * 4),
              static_cast<UINT>(scaled_bgra.size()), scaled_bgra.data(),
              &wic_bmp)) ||
          !wic_bmp) {
        continue;
      }

      ComPtr<IWICPalette> palette;
      if (FAILED(factory->CreatePalette(&palette)) || !palette) continue;
      if (FAILED(palette->InitializeFromBitmap(wic_bmp.Get(), 256, FALSE))) {
        continue;
      }
      frame_enc->SetPalette(palette.Get());

      WICPixelFormatGUID idx_fmt = GUID_WICPixelFormat8bppIndexed;
      frame_enc->SetPixelFormat(&idx_fmt);

      ComPtr<IWICFormatConverter> conv;
      if (FAILED(factory->CreateFormatConverter(&conv)) || !conv) continue;
      if (FAILED(conv->Initialize(wic_bmp.Get(), GUID_WICPixelFormat8bppIndexed,
                                  WICBitmapDitherTypeSpiral8x8, palette.Get(),
                                  0.0, WICBitmapPaletteTypeCustom))) {
        continue;
      }

      if (SUCCEEDED(frame_enc->WriteSource(conv.Get(), nullptr)) &&
          SUCCEEDED(frame_enc->Commit())) {
        ++frames_written;
        next_ts = ts + step_100ns;
      }
    }

    if (frames_written > 0 && SUCCEEDED(encoder->Commit())) {
      success = true;
    }
  } while (false);

  if (!success) {
    ::DeleteFileW(target_path.c_str());
  }
  ::MFShutdown();
  if (did_com) ::CoUninitialize();
  return success;
}

int64_t QueryVideoDurationMs(const std::wstring& video_path) {
  ComPtr<IMFSourceReader> reader;
  if (FAILED(::MFCreateSourceReaderFromURL(video_path.c_str(), nullptr,
                                           &reader)) ||
      !reader) {
    return 0;
  }
  PROPVARIANT var;
  ::PropVariantInit(&var);
  int64_t dur_ms = 0;
  if (SUCCEEDED(reader->GetPresentationAttribute(
          static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE), MF_PD_DURATION,
          &var))) {
    if (var.vt == VT_UI8) {
      dur_ms = static_cast<int64_t>(var.uhVal.QuadPart / 10000ULL);
    } else if (var.vt == VT_I8) {
      dur_ms = var.hVal.QuadPart / 10000LL;
    }
    ::PropVariantClear(&var);
  }
  return dur_ms;
}

bool PathsEqualInsensitive(const std::wstring& a, const std::wstring& b) {
  auto norm = [](std::wstring s) {
    for (wchar_t& ch : s) {
      if (ch == L'/') ch = L'\\';
    }
    return s;
  };
  std::wstring na = norm(a);
  std::wstring nb = norm(b);
  return ::_wcsicmp(na.c_str(), nb.c_str()) == 0;
}

bool TranscodeVideoSegments(
    const std::wstring& src_path, const std::wstring& dst_path,
    const std::vector<std::pair<int64_t, int64_t>>& ranges_ms,
    int64_t* out_duration_ms) {
  if (src_path.empty() || dst_path.empty() || ranges_ms.empty()) return false;

  HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
  ::MFStartup(MF_VERSION);

  bool success = false;
  int64_t total_out_100ns = 0;

  do {
    ComPtr<IMFSourceReader> reader;
    auto r_attrs = CreateHardwareMfAttributes(true);
    if (FAILED(::MFCreateSourceReaderFromURL(src_path.c_str(), r_attrs.Get(),
                                             &reader)) ||
        !reader) {
      if (FAILED(::MFCreateSourceReaderFromURL(src_path.c_str(), nullptr,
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
      if (FAILED(reader->GetNativeMediaType(idx, 0, &native_mt)) || !native_mt) {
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

    ComPtr<IMFMediaType> rgb_type;
    ::MFCreateMediaType(&rgb_type);
    rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
    if (FAILED(reader->SetCurrentMediaType(in_v_idx, nullptr, rgb_type.Get()))) {
      break;
    }

    ComPtr<IMFMediaType> actual_v;
    if (FAILED(reader->GetCurrentMediaType(in_v_idx, &actual_v)) || !actual_v) {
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
    if (FAILED(::MFGetAttributeRatio(actual_v.Get(), MF_MT_FRAME_RATE, &fps_num,
                                     &fps_den)) ||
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
        SUCCEEDED(reader->SetCurrentMediaType(in_a_idx, nullptr, pcm_req.Get()))) {
      has_audio = true;
    }

    ComPtr<IMFSinkWriter> writer;
    auto w_attrs = CreateHardwareMfAttributes(false);
    if (FAILED(::MFCreateSinkWriterFromURL(dst_path.c_str(), nullptr,
                                           w_attrs.Get(), &writer)) ||
        !writer) {
      if (FAILED(::MFCreateSinkWriterFromURL(dst_path.c_str(), nullptr, nullptr,
                                             &writer)) ||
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
            static_cast<UINT64>(vw) * vh * 4ULL, 2000000ULL, 20000000ULL)));
    v_out->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    ::MFSetAttributeSize(v_out.Get(), MF_MT_FRAME_SIZE, vw, vh);
    ::MFSetAttributeRatio(v_out.Get(), MF_MT_FRAME_RATE, fps_num, fps_den);
    ::MFSetAttributeRatio(v_out.Get(), MF_MT_PIXEL_ASPECT_RATIO, 1, 1);
    if (FAILED(writer->AddStream(v_out.Get(), &out_v_idx))) break;

    ComPtr<IMFMediaType> v_in;
    ::MFCreateMediaType(&v_in);
    v_in->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    v_in->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
    v_in->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive);
    ::MFSetAttributeSize(v_in.Get(), MF_MT_FRAME_SIZE, vw, vh);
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
      a_out->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 20000);

      if (SUCCEEDED(writer->AddStream(a_out.Get(), &out_a_idx)) &&
          SUCCEEDED(writer->SetInputMediaType(out_a_idx, pcm_req.Get(),
                                              nullptr))) {
        writer_has_audio = true;
      }
    }

    if (FAILED(writer->BeginWriting())) break;

    bool write_ok = true;
    int64_t last_out_v_ts = -1;
    int64_t last_out_a_ts = -1;
    UINT32 abs_stride =
        static_cast<UINT32>(src_stride >= 0 ? src_stride : -src_stride);
    DWORD row_bytes = vw * 4;
    DWORD out_bytes = row_bytes * vh;
    DWORD required_src_bytes = abs_stride * vh;

    for (const auto& seg : ranges_ms) {
      if (seg.second <= seg.first) continue;
      int64_t seg_start_100ns = seg.first * 10000LL;
      int64_t seg_end_100ns = seg.second * 10000LL;

      PROPVARIANT seek_var;
      ::PropVariantInit(&seek_var);
      seek_var.vt = VT_I8;
      seek_var.hVal.QuadPart = seg_start_100ns;
      reader->SetCurrentPosition(GUID_NULL, seek_var);
      ::PropVariantClear(&seek_var);

      bool v_done = false;
      bool a_done = !writer_has_audio;
      bool v_eof = false;
      bool a_eof = !writer_has_audio;
      int64_t seg_max_dur = 0;

      while (!(v_done && a_done) && !(v_eof && a_eof)) {
        DWORD stream_idx = 0;
        DWORD flags = 0;
        LONGLONG ts = 0;
        ComPtr<IMFSample> sample;
        HRESULT rhr = reader->ReadSample(
            static_cast<DWORD>(MF_SOURCE_READER_ANY_STREAM), 0, &stream_idx,
            &flags, &ts, &sample);
        if (FAILED(rhr)) {
          break;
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
          if (ts < seg_start_100ns) continue;
          if (ts > seg_end_100ns) {
            v_done = true;
            continue;
          }
          int64_t rel_ts = (std::max)(int64_t{0}, ts - seg_start_100ns);
          LONGLONG dur = 0;
          sample->GetSampleDuration(&dur);
          if (dur <= 0) {
            dur = (static_cast<LONGLONG>(fps_den) * 10000000LL) /
                  static_cast<LONGLONG>(fps_num);
          }

          ComPtr<IMFMediaBuffer> src_buf;
          if (SUCCEEDED(sample->ConvertToContiguousBuffer(&src_buf))) {
            BYTE* sdata = nullptr;
            DWORD slen = 0;
            if (SUCCEEDED(src_buf->Lock(&sdata, nullptr, &slen))) {
              if (abs_stride >= row_bytes && slen >= required_src_bytes) {
                ComPtr<IMFMediaBuffer> dst_buf;
                if (SUCCEEDED(::MFCreateMemoryBuffer(out_bytes, &dst_buf))) {
                  BYTE* ddata = nullptr;
                  if (SUCCEEDED(dst_buf->Lock(&ddata, nullptr, nullptr))) {
                    for (UINT32 r = 0; r < vh; ++r) {
                      UINT32 src_r = (src_stride >= 0) ? (vh - 1 - r) : r;
                      std::memcpy(
                          ddata + static_cast<size_t>(r) * row_bytes,
                          sdata + static_cast<size_t>(src_r) * abs_stride,
                          row_bytes);
                    }
                    dst_buf->Unlock();
                    dst_buf->SetCurrentLength(out_bytes);
                    ComPtr<IMFSample> out_sample;
                    if (SUCCEEDED(::MFCreateSample(&out_sample))) {
                      int64_t out_ts = total_out_100ns + rel_ts;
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
                      }
                    }
                  }
                }
              }
              src_buf->Unlock();
            }
          }
          seg_max_dur = (std::max)(seg_max_dur, rel_ts + dur);
        } else if (writer_has_audio && stream_idx == in_a_idx && !a_done) {
          if (ts < seg_start_100ns) continue;
          if (ts > seg_end_100ns) {
            a_done = true;
            continue;
          }
          int64_t rel_ts = (std::max)(int64_t{0}, ts - seg_start_100ns);
          LONGLONG dur = 0;
          sample->GetSampleDuration(&dur);
          int64_t out_ts = total_out_100ns + rel_ts;
          if (out_ts <= last_out_a_ts) {
            out_ts = last_out_a_ts + 10000LL;
          }
          last_out_a_ts = out_ts;
          sample->SetSampleTime(out_ts);
          if (FAILED(writer->WriteSample(out_a_idx, sample.Get()))) {
            write_ok = false;
          }
          seg_max_dur = (std::max)(seg_max_dur, rel_ts + dur);
        }
        if (!write_ok) break;
      }
      total_out_100ns +=
          (std::max)(seg_max_dur, seg_end_100ns - seg_start_100ns);
      if (!write_ok) break;
    }

    if (write_ok && total_out_100ns > 0 && SUCCEEDED(writer->Finalize())) {
      success = true;
    }
  } while (false);

  if (out_duration_ms) {
    *out_duration_ms = total_out_100ns / 10000LL;
  }
  ::MFShutdown();
  if (did_com) ::CoUninitialize();
  return success;
}

namespace {

class WinVideoTexturePlayer
    : public std::enable_shared_from_this<WinVideoTexturePlayer> {
 public:
  struct PixelBufferLease {
    std::shared_ptr<const std::vector<uint8_t>> frame;
    FlutterDesktopPixelBuffer descriptor = {};
  };

  std::atomic<int64_t> texture_id{-1};
  std::mutex join_mutex;
  int64_t duration_ms = 0;
  int width = 0;
  int height = 0;
  bool has_audio = false;

  std::unique_ptr<flutter::TextureVariant> texture_variant;
  std::mutex frame_mutex;
  std::shared_ptr<const std::vector<uint8_t>> front_frame;
  std::array<std::shared_ptr<std::vector<uint8_t>>, 3> decode_pool;

  std::atomic<bool> playing{false};
  std::atomic<bool> disposed{false};
  std::atomic<bool> muted{false};
  std::atomic<float> volume{1.0f};
  std::atomic<float> speed{1.0f};
  std::atomic<int64_t> position_ms{0};
  std::atomic<int64_t> seek_request_ms{-1};
  std::atomic<bool> reanchor_clock{false};

  std::wstring video_path;
  flutter::TextureRegistrar* registrar = nullptr;
  std::thread worker;

  static void CreateAsync(
      const std::wstring& path, flutter::TextureRegistrar* reg,
      std::function<bool(std::shared_ptr<WinVideoTexturePlayer>)> on_ready) {
    if (!reg || path.empty()) {
      PostToPlatformThread([on_ready]() {
        if (on_ready) on_ready(nullptr);
      });
      return;
    }

    auto player = std::make_shared<WinVideoTexturePlayer>();
    player->video_path = path;
    player->registrar = reg;

    std::thread([player, path, on_ready]() {
      HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
      bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
      ::MFStartup(MF_VERSION);

      bool probed_ok = false;
      do {
        ComPtr<IMFSourceReader> probe_reader;
        auto attrs = CreateHardwareMfAttributes(true);
        if (FAILED(::MFCreateSourceReaderFromURL(path.c_str(), attrs.Get(),
                                                 &probe_reader)) ||
            !probe_reader) {
          if (FAILED(::MFCreateSourceReaderFromURL(path.c_str(), nullptr,
                                                   &probe_reader)) ||
              !probe_reader) {
            break;
          }
        }

        PROPVARIANT var;
        ::PropVariantInit(&var);
        if (SUCCEEDED(probe_reader->GetPresentationAttribute(
                static_cast<DWORD>(MF_SOURCE_READER_MEDIASOURCE),
                MF_PD_DURATION, &var))) {
          if (var.vt == VT_UI8) {
            player->duration_ms =
                static_cast<int64_t>(var.uhVal.QuadPart / 10000ULL);
          } else if (var.vt == VT_I8) {
            player->duration_ms = var.hVal.QuadPart / 10000LL;
          }
          ::PropVariantClear(&var);
        }

        ComPtr<IMFMediaType> rgb_type;
        ::MFCreateMediaType(&rgb_type);
        rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
        rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
        if (FAILED(probe_reader->SetCurrentMediaType(
                static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                nullptr, rgb_type.Get()))) {
          break;
        }

        ComPtr<IMFMediaType> actual_v;
        UINT32 vw = 0;
        UINT32 vh = 0;
        if (FAILED(probe_reader->GetCurrentMediaType(
                static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
                &actual_v)) ||
            !actual_v ||
            FAILED(::MFGetAttributeSize(actual_v.Get(), MF_MT_FRAME_SIZE, &vw,
                                        &vh)) ||
            vw == 0 || vh == 0) {
          break;
        }

        player->width = static_cast<int>(vw);
        player->height = static_cast<int>(vh);

        ComPtr<IMFMediaType> probe_audio;
        if (SUCCEEDED(probe_reader->GetCurrentMediaType(
                static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM),
                &probe_audio))) {
          player->has_audio = true;
        }

        UINT32 stride_u = 0;
        INT32 default_stride = static_cast<INT32>(vw * 4);
        if (SUCCEEDED(actual_v->GetUINT32(MF_MT_DEFAULT_STRIDE, &stride_u)) &&
            stride_u != 0) {
          default_stride = static_cast<INT32>(stride_u);
        }

        for (int i = 0; i < 8; ++i) {
          DWORD flags = 0;
          ComPtr<IMFSample> sample;
          if (FAILED(probe_reader->ReadSample(
                  static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0,
                  nullptr, &flags, nullptr, &sample)) ||
              (flags & MF_SOURCE_READERF_ENDOFSTREAM)) {
            break;
          }
          if (!sample) continue;
          if (player->DecodeSampleIntoFrontBuffer(sample.Get(),
                                                  default_stride)) {
            break;
          }
        }
        probed_ok = true;
      } while (false);

      ::MFShutdown();
      if (did_com) ::CoUninitialize();

      PostToPlatformThread([player, probed_ok, on_ready]() {
        auto cur_gate = Gate();
        flutter::TextureRegistrar* active_reg = nullptr;
        if (cur_gate) {
          std::lock_guard<std::mutex> lock(cur_gate->mutex);
          active_reg = cur_gate->texture_registrar;
        }
        if (!probed_ok || player->disposed.load() || !active_reg) {
          if (on_ready) on_ready(nullptr);
          return;
        }
        player->registrar = active_reg;

        std::weak_ptr<WinVideoTexturePlayer> weak_self = player;
        player->texture_variant = std::make_unique<flutter::TextureVariant>(
            flutter::PixelBufferTexture(
                [weak_self](size_t, size_t)
                    -> const FlutterDesktopPixelBuffer* {
                  auto self = weak_self.lock();
                  if (!self || self->disposed.load()) return nullptr;
                  std::shared_ptr<const std::vector<uint8_t>> frame;
                  int w = 0;
                  int h = 0;
                  {
                    std::lock_guard<std::mutex> lock(self->frame_mutex);
                    frame = self->front_frame;
                    w = self->width;
                    h = self->height;
                  }
                  if (!frame || frame->empty() || w <= 0 || h <= 0) {
                    return nullptr;
                  }
                  auto* lease = new PixelBufferLease();
                  lease->frame = std::move(frame);
                  lease->descriptor.buffer = lease->frame->data();
                  lease->descriptor.width = static_cast<size_t>(w);
                  lease->descriptor.height = static_cast<size_t>(h);
                  lease->descriptor.release_context = lease;
                  lease->descriptor.release_callback = [](void* ctx) {
                    delete static_cast<PixelBufferLease*>(ctx);
                  };
                  return &lease->descriptor;
                }));

        int64_t registered_tid =
            active_reg->RegisterTexture(player->texture_variant.get());
        player->texture_id.store(registered_tid, std::memory_order_release);
        bool accepted = on_ready ? on_ready(player) : false;
        if (!accepted) {
          player->disposed.store(true, std::memory_order_release);
          if (registered_tid >= 0) {
            player->texture_id.store(-1, std::memory_order_release);
            auto keep_alive = player;
            active_reg->UnregisterTexture(registered_tid, [keep_alive]() {});
          }
          return;
        }
        NotifyTextureFrameAvailable(registered_tid);
        player->worker = std::thread([player]() { player->RunLoop(); });
      });
    }).detach();
  }

  std::shared_ptr<std::vector<uint8_t>> AcquireDecodeBuffer(size_t total_bytes) {
    for (auto& slot : decode_pool) {
      if (!slot) {
        slot = std::make_shared<std::vector<uint8_t>>(total_bytes);
        return slot;
      }
      if (slot.use_count() == 1) {
        if (slot->size() != total_bytes) {
          slot->resize(total_bytes);
        }
        return slot;
      }
    }
    return std::make_shared<std::vector<uint8_t>>(total_bytes);
  }

  bool DecodeSampleIntoFrontBuffer(IMFSample* sample, INT32 src_stride) {
    if (!sample || width <= 0 || height <= 0) return false;
    ComPtr<IMFMediaBuffer> buf;
    if (FAILED(sample->ConvertToContiguousBuffer(&buf))) return false;
    BYTE* data = nullptr;
    DWORD len = 0;
    if (FAILED(buf->Lock(&data, nullptr, &len))) return false;

    size_t row_bytes = static_cast<size_t>(width) * 4;
    size_t total_bytes = row_bytes * static_cast<size_t>(height);
    UINT32 abs_stride =
        static_cast<UINT32>(src_stride >= 0 ? src_stride : -src_stride);
    bool decoded = false;
    if (abs_stride >= row_bytes &&
        len >= static_cast<DWORD>(abs_stride * static_cast<UINT32>(height))) {
      auto frame = AcquireDecodeBuffer(total_bytes);
      if (snipsnap_bgra_to_rgba_top_down(
              data, static_cast<int32_t>(width), static_cast<int32_t>(height),
              static_cast<int32_t>(abs_stride), src_stride < 0,
              frame->data())) {
        std::lock_guard<std::mutex> lock(frame_mutex);
        front_frame = std::move(frame);
        decoded = true;
      }
    }
    buf->Unlock();
    return decoded;
  }

  void RunLoop() {
    HRESULT com_hr = ::CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    bool did_com = (com_hr == S_OK || com_hr == S_FALSE);
    ::MFStartup(MF_VERSION);

    ComPtr<IMFSourceReader> reader;
    auto attrs = CreateHardwareMfAttributes(true);
    HRESULT hr = ::MFCreateSourceReaderFromURL(video_path.c_str(), attrs.Get(),
                                               &reader);
    if (FAILED(hr) || !reader) {
      hr = ::MFCreateSourceReaderFromURL(video_path.c_str(), nullptr, &reader);
    }

    DWORD v_stream_idx = static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM);
    DWORD a_stream_idx = static_cast<DWORD>(MF_SOURCE_READER_FIRST_AUDIO_STREAM);
    INT32 v_stride = width * 4;
    if (SUCCEEDED(hr) && reader) {
      bool got_v = false;
      bool got_a = false;
      for (DWORD idx = 0; idx < 16; ++idx) {
        ComPtr<IMFMediaType> native_mt;
        if (FAILED(reader->GetNativeMediaType(idx, 0, &native_mt)) ||
            !native_mt) {
          break;
        }
        GUID maj = GUID_NULL;
        if (SUCCEEDED(native_mt->GetGUID(MF_MT_MAJOR_TYPE, &maj))) {
          if (!got_v && maj == MFMediaType_Video) {
            v_stream_idx = idx;
            got_v = true;
          } else if (!got_a && maj == MFMediaType_Audio) {
            a_stream_idx = idx;
            got_a = true;
          }
        }
      }

      ComPtr<IMFMediaType> rgb_type;
      ::MFCreateMediaType(&rgb_type);
      rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
      rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
      reader->SetCurrentMediaType(v_stream_idx, nullptr, rgb_type.Get());
      ComPtr<IMFMediaType> actual_v;
      if (SUCCEEDED(reader->GetCurrentMediaType(v_stream_idx, &actual_v)) &&
          actual_v) {
        UINT32 su = 0;
        if (SUCCEEDED(actual_v->GetUINT32(MF_MT_DEFAULT_STRIDE, &su)) &&
            su != 0) {
          v_stride = static_cast<INT32>(su);
        }
      }
      if (has_audio && got_a) {
        ComPtr<IMFMediaType> pcm_type;
        ::MFCreateMediaType(&pcm_type);
        pcm_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Audio);
        pcm_type->SetGUID(MF_MT_SUBTYPE, MFAudioFormat_PCM);
        pcm_type->SetUINT32(MF_MT_AUDIO_BITS_PER_SAMPLE, 16);
        pcm_type->SetUINT32(MF_MT_AUDIO_SAMPLES_PER_SECOND, 48000);
        pcm_type->SetUINT32(MF_MT_AUDIO_NUM_CHANNELS, 2);
        pcm_type->SetUINT32(MF_MT_AUDIO_BLOCK_ALIGNMENT, 4);
        pcm_type->SetUINT32(MF_MT_AUDIO_AVG_BYTES_PER_SECOND, 192000);
        reader->SetCurrentMediaType(a_stream_idx, nullptr, pcm_type.Get());
      }
    }

    ComPtr<IMMDeviceEnumerator> enumerator;
    ComPtr<IMMDevice> render_dev;
    ComPtr<IAudioClient> render_client;
    ComPtr<IAudioRenderClient> audio_render;
    UINT32 render_buf_frames = 0;
    UINT32 render_rate = 48000;
    UINT32 render_channels = 2;
    bool render_float = true;
    UINT16 render_bits_per_sample = 16;
    bool audio_ready = false;
    bool audio_started = false;

    if (has_audio &&
        SUCCEEDED(::CoCreateInstance(__uuidof(MMDeviceEnumerator), nullptr,
                                     CLSCTX_ALL, IID_PPV_ARGS(&enumerator))) &&
        enumerator &&
        SUCCEEDED(enumerator->GetDefaultAudioEndpoint(eRender, eConsole,
                                                      &render_dev)) &&
        render_dev &&
        SUCCEEDED(render_dev->Activate(
            __uuidof(IAudioClient), CLSCTX_ALL, nullptr,
            reinterpret_cast<void**>(render_client.GetAddressOf()))) &&
        render_client) {
      WAVEFORMATEX* rfmt = nullptr;
      if (SUCCEEDED(render_client->GetMixFormat(&rfmt)) && rfmt) {
        render_rate = (std::max)(
            UINT32{1}, static_cast<UINT32>(rfmt->nSamplesPerSec));
        render_channels =
            (std::max)(UINT32{1}, static_cast<UINT32>(rfmt->nChannels));
        render_bits_per_sample = rfmt->wBitsPerSample;
        render_float = (rfmt->wFormatTag == WAVE_FORMAT_IEEE_FLOAT);
        if (rfmt->wFormatTag == WAVE_FORMAT_EXTENSIBLE && rfmt->cbSize >= 22) {
          const auto* ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE*>(rfmt);
          static const GUID kFloatSub = {
              0x00000003,
              0x0000,
              0x0010,
              {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}};
          render_float =
              std::memcmp(&ext->SubFormat, &kFloatSub, sizeof(GUID)) == 0;
        }
        if (SUCCEEDED(render_client->Initialize(AUDCLNT_SHAREMODE_SHARED, 0,
                                                2000000, 0, rfmt, nullptr)) &&
            SUCCEEDED(render_client->GetBufferSize(&render_buf_frames)) &&
            SUCCEEDED(render_client->GetService(IID_PPV_ARGS(&audio_render)))) {
          audio_ready = true;
        }
        ::CoTaskMemFree(rfmt);
      }
    }

    std::deque<float> audio_fifo;
    double audio_src_phase = 0.0;

    auto stop_and_flush_audio = [&]() {
      audio_fifo.clear();
      audio_src_phase = 0.0;
      if (audio_ready && render_client) {
        if (audio_started) {
          render_client->Stop();
          audio_started = false;
        }
        render_client->Reset();
      }
    };

    auto flush_audio_fifo = [&]() {
      if (!audio_ready || !render_client || !audio_render ||
          audio_fifo.size() < 2) {
        return;
      }
      if (!audio_started) {
        if (SUCCEEDED(render_client->Start())) {
          audio_started = true;
        } else {
          return;
        }
      }
      UINT32 padding = 0;
      if (FAILED(render_client->GetCurrentPadding(&padding))) return;
      UINT32 avail =
          (render_buf_frames > padding) ? (render_buf_frames - padding) : 0;
      if (avail == 0) return;

      double cur_spd =
          static_cast<double>(std::clamp(speed.load(), 0.25f, 4.0f));
      double step = (48000.0 * cur_spd) / static_cast<double>(render_rate);
      if (step <= 0.0) return;

      size_t avail_in_frames = audio_fifo.size() / 2;
      double max_phase = static_cast<double>(avail_in_frames) - 1.0001;
      if (max_phase <= audio_src_phase) return;
      UINT32 can_produce =
          static_cast<UINT32>((max_phase - audio_src_phase) / step) + 1;
      UINT32 out_frames = (std::min)(avail, can_produce);
      if (out_frames == 0) return;

      BYTE* rdata = nullptr;
      if (SUCCEEDED(audio_render->GetBuffer(out_frames, &rdata)) && rdata) {
        float gain = muted.load() ? 0.0f : volume.load();
        double phase = audio_src_phase;
        for (UINT32 f = 0; f < out_frames; ++f) {
          size_t idx0 = static_cast<size_t>(phase);
          size_t idx1 = (std::min)(idx0 + 1, avail_in_frames - 1);
          float frac = static_cast<float>(phase - static_cast<double>(idx0));
          float l0 = audio_fifo[idx0 * 2 + 0];
          float r0 = audio_fifo[idx0 * 2 + 1];
          float l1 = audio_fifo[idx1 * 2 + 0];
          float r1 = audio_fifo[idx1 * 2 + 1];
          float sl = (l0 + (l1 - l0) * frac) * gain;
          float sr = (r0 + (r1 - r0) * frac) * gain;

          if (render_float) {
            float* out_f = reinterpret_cast<float*>(rdata) +
                           static_cast<size_t>(f) * render_channels;
            out_f[0] = sl;
            if (render_channels >= 2) out_f[1] = sr;
            for (UINT32 ch = 2; ch < render_channels; ++ch) {
              out_f[ch] = 0.0f;
            }
          } else if (render_bits_per_sample == 32) {
            int32_t* out_i32 = reinterpret_cast<int32_t*>(rdata) +
                               static_cast<size_t>(f) * render_channels;
            out_i32[0] = static_cast<int32_t>(
                std::clamp(sl, -1.0f, 1.0f) * 2147483647.0f);
            if (render_channels >= 2) {
              out_i32[1] = static_cast<int32_t>(
                  std::clamp(sr, -1.0f, 1.0f) * 2147483647.0f);
            }
            for (UINT32 ch = 2; ch < render_channels; ++ch) {
              out_i32[ch] = 0;
            }
          } else if (render_bits_per_sample == 24) {
            uint8_t* out_b =
                rdata + static_cast<size_t>(f) * render_channels * 3;
            auto write_s24 = [](uint8_t* dst, float s) {
              int32_t v = static_cast<int32_t>(
                  std::clamp(s, -1.0f, 1.0f) * 8388607.0f);
              dst[0] = static_cast<uint8_t>(v & 0xFF);
              dst[1] = static_cast<uint8_t>((v >> 8) & 0xFF);
              dst[2] = static_cast<uint8_t>((v >> 16) & 0xFF);
            };
            write_s24(out_b, sl);
            if (render_channels >= 2) write_s24(out_b + 3, sr);
            for (UINT32 ch = 2; ch < render_channels; ++ch) {
              out_b[ch * 3 + 0] = 0;
              out_b[ch * 3 + 1] = 0;
              out_b[ch * 3 + 2] = 0;
            }
          } else if (render_bits_per_sample == 16) {
            int16_t* out_i = reinterpret_cast<int16_t*>(rdata) +
                             static_cast<size_t>(f) * render_channels;
            out_i[0] =
                static_cast<int16_t>(std::clamp(sl, -1.0f, 1.0f) * 32767.0f);
            if (render_channels >= 2) {
              out_i[1] =
                  static_cast<int16_t>(std::clamp(sr, -1.0f, 1.0f) * 32767.0f);
            }
            for (UINT32 ch = 2; ch < render_channels; ++ch) {
              out_i[ch] = 0;
            }
          }
          phase += step;
        }
        audio_render->ReleaseBuffer(out_frames, 0);

        size_t consumed_frames = static_cast<size_t>(phase);
        if (consumed_frames >= avail_in_frames) {
          audio_fifo.clear();
          audio_src_phase = 0.0;
        } else {
          audio_fifo.erase(audio_fifo.begin(),
                           audio_fifo.begin() +
                               static_cast<std::ptrdiff_t>(consumed_frames * 2));
          audio_src_phase = phase - static_cast<double>(consumed_frames);
        }
      }
    };

    auto last_progress_emit = std::chrono::steady_clock::now();
    bool need_clock_anchor = true;
    auto wall_anchor = std::chrono::steady_clock::now();
    int64_t media_anchor_ms = 0;

    while (!disposed.load() && reader) {
      int64_t req_seek = seek_request_ms.exchange(-1);
      if (req_seek >= 0) {
        int64_t clamped = std::clamp<int64_t>(req_seek, 0, duration_ms);
        int64_t target_100ns = clamped * 10000LL;
        stop_and_flush_audio();

        PROPVARIANT var;
        ::PropVariantInit(&var);
        var.vt = VT_I8;
        var.hVal.QuadPart = target_100ns;
        reader->SetCurrentPosition(GUID_NULL, var);
        ::PropVariantClear(&var);
        position_ms.store(clamped);
        need_clock_anchor = true;

        ComPtr<IMFSample> best_sample;
        LONGLONG best_ts = 0;
        for (int i = 0; i < 120 && !disposed.load(); ++i) {
          DWORD flags = 0;
          LONGLONG ts = 0;
          ComPtr<IMFSample> s;
          if (FAILED(reader->ReadSample(v_stream_idx, 0, nullptr, &flags, &ts,
                                        &s)) ||
              (flags & MF_SOURCE_READERF_ENDOFSTREAM)) {
            break;
          }
          if (!s) continue;
          best_sample = s;
          best_ts = ts;
          if (ts >= target_100ns - 200000LL) {
            break;
          }
        }
        int64_t cur_tid = texture_id.load(std::memory_order_acquire);
        if (best_sample &&
            DecodeSampleIntoFrontBuffer(best_sample.Get(), v_stride)) {
          NotifyTextureFrameAvailable(cur_tid);
          position_ms.store((std::max)(clamped, best_ts / 10000LL));
        }

        if (cur_tid >= 0) {
          EncodableMap prog;
          prog[EncodableValue("textureId")] = EncodableValue(cur_tid);
          prog[EncodableValue("positionMs")] =
              EncodableValue(position_ms.load());
          prog[EncodableValue("isPlaying")] = EncodableValue(playing.load());
          InvokeDartMethod("onVideoPlayerProgress", EncodableValue(prog));
        }
      }

      if (!playing.load()) {
        if (audio_started || !audio_fifo.empty()) {
          stop_and_flush_audio();
        }
        need_clock_anchor = true;
        std::this_thread::sleep_for(std::chrono::milliseconds(16));
        continue;
      }

      flush_audio_fifo();

      DWORD stream_idx = 0;
      DWORD flags = 0;
      LONGLONG ts = 0;
      ComPtr<IMFSample> sample;
      HRESULT rhr = reader->ReadSample(
          static_cast<DWORD>(MF_SOURCE_READER_ANY_STREAM), 0, &stream_idx,
          &flags, &ts, &sample);
      if (FAILED(rhr) ||
          ((flags & MF_SOURCE_READERF_ENDOFSTREAM) &&
           stream_idx == v_stream_idx) ||
          ((flags & MF_SOURCE_READERF_ENDOFSTREAM) && !sample && !has_audio)) {
        stop_and_flush_audio();
        playing.store(false);
        position_ms.store(duration_ms);
        int64_t cur_tid = texture_id.load(std::memory_order_acquire);
        if (cur_tid >= 0) {
          EncodableMap prog;
          prog[EncodableValue("textureId")] = EncodableValue(cur_tid);
          prog[EncodableValue("positionMs")] = EncodableValue(duration_ms);
          prog[EncodableValue("isPlaying")] = EncodableValue(false);
          InvokeDartMethod("onVideoPlayerProgress", EncodableValue(prog));

          EncodableMap done_args;
          done_args[EncodableValue("textureId")] = EncodableValue(cur_tid);
          InvokeDartMethod("onVideoPlayerCompleted", EncodableValue(done_args));
        }
        continue;
      }
      if (!sample) continue;

      if (stream_idx == a_stream_idx && has_audio && audio_ready &&
          audio_render) {
        ComPtr<IMFMediaBuffer> abuf;
        if (SUCCEEDED(sample->ConvertToContiguousBuffer(&abuf))) {
          BYTE* adata = nullptr;
          DWORD alen = 0;
          if (SUCCEEDED(abuf->Lock(&adata, nullptr, &alen)) && alen >= 4) {
            UINT32 in_frames = alen / 4;
            const int16_t* pcm = reinterpret_cast<const int16_t*>(adata);
            for (UINT32 f = 0; f < in_frames; ++f) {
              audio_fifo.push_back(static_cast<float>(pcm[f * 2 + 0]) /
                                   32768.0f);
              audio_fifo.push_back(static_cast<float>(pcm[f * 2 + 1]) /
                                   32768.0f);
            }
            while (audio_fifo.size() > 192000) {
              audio_fifo.pop_front();
              audio_fifo.pop_front();
            }
            abuf->Unlock();
            flush_audio_fifo();
          }
        }
        continue;
      }

      if (stream_idx == v_stream_idx) {
        int64_t frame_ms = ts / 10000LL;
        if (need_clock_anchor || reanchor_clock.exchange(false)) {
          wall_anchor = std::chrono::steady_clock::now();
          media_anchor_ms = frame_ms;
          need_clock_anchor = false;
        } else {
          float cur_spd = std::clamp(speed.load(), 0.25f, 4.0f);
          int64_t target_wall_ms = static_cast<int64_t>(
              static_cast<double>(frame_ms - media_anchor_ms) / cur_spd);
          auto due = wall_anchor + std::chrono::milliseconds(target_wall_ms);
          while (!disposed.load() && playing.load() &&
                 seek_request_ms.load() < 0 && !reanchor_clock.load() &&
                 std::chrono::steady_clock::now() < due) {
            flush_audio_fifo();
            auto rem_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                              due - std::chrono::steady_clock::now())
                              .count();
            std::this_thread::sleep_for(
                std::chrono::milliseconds(std::clamp<int64_t>(rem_ms, 1, 10)));
          }
        }
        if (disposed.load() || seek_request_ms.load() >= 0) continue;

        int64_t cur_tid = texture_id.load(std::memory_order_acquire);
        if (DecodeSampleIntoFrontBuffer(sample.Get(), v_stride)) {
          NotifyTextureFrameAvailable(cur_tid);
        }
        position_ms.store(frame_ms);

        auto now = std::chrono::steady_clock::now();
        if (cur_tid >= 0 &&
            std::chrono::duration_cast<std::chrono::milliseconds>(
                now - last_progress_emit)
                    .count() >= 33) {
          last_progress_emit = now;
          EncodableMap prog;
          prog[EncodableValue("textureId")] = EncodableValue(cur_tid);
          prog[EncodableValue("positionMs")] = EncodableValue(frame_ms);
          prog[EncodableValue("isPlaying")] = EncodableValue(true);
          InvokeDartMethod("onVideoPlayerProgress", EncodableValue(prog));
        }
      }
    }

    stop_and_flush_audio();
    audio_render.Reset();
    render_client.Reset();
    render_dev.Reset();
    enumerator.Reset();
    reader.Reset();
    attrs.Reset();
    ::MFShutdown();
    if (did_com) ::CoUninitialize();
  }

  void Play() {
    if (duration_ms > 0 && position_ms.load() >= duration_ms - 40) {
      seek_request_ms.store(0);
    }
    playing.store(true);
  }
  void Pause() { playing.store(false); }
  void Seek(int64_t ms) { seek_request_ms.store(ms); }
  void SetVolume(float v) { volume.store(std::clamp(v, 0.0f, 1.0f)); }
  void SetMuted(bool m) { muted.store(m); }
  void SetSpeed(float s) {
    speed.store(std::clamp(s, 0.25f, 4.0f));
    reanchor_clock.store(true);
  }

  void UnregisterTextureIfNeeded() {
    int64_t tid = texture_id.exchange(-1, std::memory_order_acq_rel);
    if (tid < 0) return;
    auto gate = Gate();
    if (!gate) return;
    std::lock_guard<std::mutex> lock(gate->mutex);
    if (gate->texture_registrar) {
      auto keep_alive = shared_from_this();
      gate->texture_registrar->UnregisterTexture(tid, [keep_alive]() {});
    }
  }

  void WaitForWorkerExit() {
    std::lock_guard<std::mutex> lock(join_mutex);
    if (worker.joinable()) {
      worker.join();
    }
  }

  void DisposeAsync(std::function<void()> on_done);

  void Dispose() {
    disposed.store(true, std::memory_order_release);
    playing.store(false);
    WaitForWorkerExit();
    UnregisterTextureIfNeeded();
  }
};

std::mutex g_players_mutex;
std::map<int64_t, std::shared_ptr<WinVideoTexturePlayer>> g_video_players;
std::vector<std::shared_ptr<WinVideoTexturePlayer>> g_disposing_video_players;

void WinVideoTexturePlayer::DisposeAsync(std::function<void()> on_done) {
  if (disposed.exchange(true, std::memory_order_acq_rel)) {
    if (on_done) on_done();
    return;
  }
  playing.store(false);
  UnregisterTextureIfNeeded();
  auto self = shared_from_this();
  {
    std::lock_guard<std::mutex> lock(g_players_mutex);
    g_disposing_video_players.push_back(self);
  }
  std::thread([self, on_done]() {
    self->WaitForWorkerExit();
    {
      std::lock_guard<std::mutex> lock(g_players_mutex);
      g_disposing_video_players.erase(
          std::remove(g_disposing_video_players.begin(),
                      g_disposing_video_players.end(), self),
          g_disposing_video_players.end());
    }
    if (on_done) on_done();
  }).detach();
}

std::shared_ptr<WinVideoTexturePlayer> FindVideoPlayer(int64_t texture_id) {
  std::lock_guard<std::mutex> lock(g_players_mutex);
  auto it = g_video_players.find(texture_id);
  return (it != g_video_players.end()) ? it->second : nullptr;
}

}  // namespace

void CreateWinVideoPlayerAsync(const std::wstring& video_path,
                               std::unique_ptr<CaptureMethodResult> result) {
  auto cur_gate = Gate();
  flutter::TextureRegistrar* tex_reg = nullptr;
  if (cur_gate) {
    std::lock_guard<std::mutex> lock(cur_gate->mutex);
    tex_reg = cur_gate->texture_registrar;
  }
  PlatformSafeResult shared_res(std::move(result));
  WinVideoTexturePlayer::CreateAsync(
      video_path, tex_reg,
      [shared_res](std::shared_ptr<WinVideoTexturePlayer> player) -> bool {
        if (!shared_res) return false;
        const int64_t tid =
            player ? player->texture_id.load(std::memory_order_acquire) : -1;
        if (!player || tid < 0) {
          shared_res->Success(EncodableValue());
          return false;
        }
        {
          std::lock_guard<std::mutex> lock(g_players_mutex);
          g_video_players[tid] = player;
        }
        EncodableMap info;
        info[EncodableValue("textureId")] = EncodableValue(tid);
        info[EncodableValue("durationMs")] =
            EncodableValue(player->duration_ms);
        info[EncodableValue("width")] = EncodableValue(player->width);
        info[EncodableValue("height")] = EncodableValue(player->height);
        info[EncodableValue("hasAudio")] = EncodableValue(player->has_audio);
        shared_res->Success(EncodableValue(info));
        return true;
      });
}

void PlayWinVideoPlayer(int64_t texture_id) {
  if (auto player = FindVideoPlayer(texture_id)) {
    player->Play();
  }
}

void PauseWinVideoPlayer(int64_t texture_id) {
  if (auto player = FindVideoPlayer(texture_id)) {
    player->Pause();
  }
}

void SeekWinVideoPlayer(int64_t texture_id, int64_t position_ms) {
  if (auto player = FindVideoPlayer(texture_id)) {
    player->Seek(position_ms);
  }
}

void SetWinVideoPlayerVolume(int64_t texture_id, float volume) {
  if (auto player = FindVideoPlayer(texture_id)) {
    player->SetVolume(volume);
  }
}

void SetWinVideoPlayerMuted(int64_t texture_id, bool muted) {
  if (auto player = FindVideoPlayer(texture_id)) {
    player->SetMuted(muted);
  }
}

void SetWinVideoPlayerSpeed(int64_t texture_id, float speed) {
  if (auto player = FindVideoPlayer(texture_id)) {
    player->SetSpeed(speed);
  }
}

void DisposeWinVideoPlayer(int64_t texture_id,
                           std::unique_ptr<CaptureMethodResult> result) {
  std::shared_ptr<WinVideoTexturePlayer> player;
  {
    std::lock_guard<std::mutex> lock(g_players_mutex);
    auto it = g_video_players.find(texture_id);
    if (it != g_video_players.end()) {
      player = it->second;
      g_video_players.erase(it);
    }
  }
  if (!player) {
    if (result) result->Success(EncodableValue());
    return;
  }
  PlatformSafeResult shared_res(std::move(result));
  player->DisposeAsync([shared_res]() {
    PostToPlatformThread([shared_res]() {
      if (shared_res) shared_res->Success(EncodableValue());
    });
  });
}

void ReleaseVideoPlayersForPath(const std::wstring& path,
                                std::function<void()> on_done) {
  std::vector<std::shared_ptr<WinVideoTexturePlayer>> to_dispose;
  {
    std::lock_guard<std::mutex> lock(g_players_mutex);
    for (auto it = g_video_players.begin(); it != g_video_players.end();) {
      if (it->second && PathsEqualInsensitive(it->second->video_path, path)) {
        to_dispose.push_back(it->second);
        it = g_video_players.erase(it);
      } else {
        ++it;
      }
    }
  }
  if (to_dispose.empty()) {
    if (on_done) on_done();
    return;
  }
  auto remaining = std::make_shared<std::atomic<size_t>>(to_dispose.size());
  for (auto& player : to_dispose) {
    player->DisposeAsync([remaining, on_done]() {
      if (remaining->fetch_sub(1) == 1 && on_done) {
        PostToPlatformThread(on_done);
      }
    });
  }
}

void DestroyAllVideoPlayers() {
  std::vector<std::shared_ptr<WinVideoTexturePlayer>> players;
  std::vector<std::shared_ptr<WinVideoTexturePlayer>> disposing;
  {
    std::lock_guard<std::mutex> lock(g_players_mutex);
    for (auto& kv : g_video_players) {
      if (kv.second) players.push_back(kv.second);
    }
    g_video_players.clear();
    disposing = g_disposing_video_players;
  }
  for (auto& p : players) {
    p->Dispose();
  }
  for (auto& p : disposing) {
    if (p) p->WaitForWorkerExit();
  }
}

}  // namespace snipsnap_win
