// Gene - Dec, 26, 2026: native Windows Media Foundation webcam recorder and draggable preview bubble
#ifndef RUNNER_WEBCAM_RECORDER_H_
#define RUNNER_WEBCAM_RECORDER_H_

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

struct VideoCaptureDeviceInfo {
  std::string id;
  std::string name;
  bool is_default = false;
};

std::vector<VideoCaptureDeviceInfo> ListVideoInputDevices();
bool CheckCameraAuthorized();

class WinWebcamRecorder {
 public:
  // Returns pause-adjusted recording elapsed ms, or < 0 while paused/counting down.
  using ElapsedMsProvider = std::function<int64_t()>;

  WinWebcamRecorder() = default;
  ~WinWebcamRecorder();

  WinWebcamRecorder(const WinWebcamRecorder&) = delete;
  WinWebcamRecorder& operator=(const WinWebcamRecorder&) = delete;

  bool Start(const std::wstring& target_path,
             const std::string& device_id,
             bool mirrored,
             RECT anchor_monitor_rect,
             ElapsedMsProvider elapsed_ms_provider);

  std::wstring Stop(bool cancel);
  bool IsRunning() const;

 private:
  void WorkerMain();
  void PreviewThreadMain(RECT anchor_monitor_rect);
  void PaintPreview(HWND hwnd, HDC hdc);
  void ReleasePreviewGdi();
  void PushPreviewFrame(const uint8_t* top_down_bgra, int width, int height);
  static LRESULT CALLBACK PreviewWndProc(HWND hwnd,
                                         UINT msg,
                                         WPARAM wparam,
                                         LPARAM lparam);

  std::wstring target_path_;
  std::string device_id_;
  bool mirrored_ = true;
  RECT anchor_monitor_rect_ = {0, 0, 1920, 1080};
  ElapsedMsProvider elapsed_ms_provider_;

  std::atomic<bool> active_{false};
  std::atomic<bool> stop_requested_{false};
  std::atomic<bool> cancelled_{false};
  std::atomic<bool> wrote_valid_video_{false};
  std::atomic<int64_t> frames_written_{0};

  std::mutex lifecycle_mutex_;
  std::mutex init_mutex_;
  std::condition_variable init_cv_;
  bool init_done_ = false;
  bool init_ok_ = false;

  std::thread worker_;
  std::thread preview_thread_;

  std::mutex preview_hwnd_mutex_;
  std::condition_variable preview_hwnd_cv_;
  HWND preview_hwnd_ = nullptr;
  bool preview_start_done_ = false;

  std::mutex preview_frame_mutex_;
  std::vector<uint8_t> preview_bgra_;
  int preview_w_ = 0;
  int preview_h_ = 0;
  std::vector<uint8_t> preview_crop_scratch_;

  // Preview UI thread only.
  HDC preview_mem_dc_ = nullptr;
  HBITMAP preview_dib_ = nullptr;
  HGDIOBJ preview_old_bmp_ = nullptr;
  uint8_t* preview_dib_bits_ = nullptr;
  int preview_dib_w_ = 0;
  int preview_dib_h_ = 0;
  double preview_dpi_scale_ = 1.0;
};

#endif  // RUNNER_WEBCAM_RECORDER_H_
