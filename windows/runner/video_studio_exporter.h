// Gene - Dec, 26, 2026: native Windows Video Studio compositor and MP4/GIF exporter
#ifndef RUNNER_VIDEO_STUDIO_EXPORTER_H_
#define RUNNER_VIDEO_STUDIO_EXPORTER_H_

#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

struct StudioZoomSegment {
  std::string id;
  int64_t start_ms = 0;
  int64_t end_ms = 0;
  double focus_x = 0.5;
  double focus_y = 0.5;
  double zoom_scale = 1.75;
  bool is_auto_generated = false;
};

struct StudioClickEvent {
  int64_t timestamp_ms = 0;
  double x = 0.5;
  double y = 0.5;
  std::string button = "left";
};

struct StudioKeystrokeEvent {
  int64_t timestamp_ms = 0;
  std::vector<std::string> keys;
  std::string display_label;
};

struct StudioVideoRect {
  double x = 0.0;
  double y = 0.0;
  double width = 0.0;
  double height = 0.0;
  double corner_radius = 0.0;
};

// Gene - Dec, 26, 2026: add webcam PiP overlay config and webcam_path to StudioExportRecipe
// struct StudioExportRecipe {
//   std::wstring video_path;
//   std::wstring target_path;
//   int64_t start_ms = 0;
//   int64_t end_ms = 0;
//   int output_width = 0;
//   int output_height = 0;
//   StudioVideoRect video_rect;
//   std::vector<uint8_t> backdrop_png_bytes;
//   bool zoom_enabled = false;
//   std::vector<StudioZoomSegment> zoom_segments;
//   std::vector<StudioClickEvent> click_events;
//   bool keystrokes_enabled = false;
//   std::string keystroke_position = "bottomCenter";
//   std::vector<StudioKeystrokeEvent> keystroke_events;
//   bool is_dark = false;
//   int gif_fps = 15;
//   int gif_max_width = 720;
// };
struct StudioWebcamConfig {
  bool enabled = false;
  std::string shape = "circle";
  std::string corner = "bottomLeft";
  double size_ratio = 0.22;
  bool mirrored = true;
  bool show_border = true;
  bool shrink_during_zoom = true;
  double margin_ratio = 0.04;
};

struct StudioExportRecipe {
  std::wstring video_path;
  std::wstring target_path;
  int64_t start_ms = 0;
  int64_t end_ms = 0;
  int output_width = 0;
  int output_height = 0;
  StudioVideoRect video_rect;
  std::vector<uint8_t> backdrop_png_bytes;
  bool zoom_enabled = false;
  std::vector<StudioZoomSegment> zoom_segments;
  std::vector<StudioClickEvent> click_events;
  bool keystrokes_enabled = false;
  std::string keystroke_position = "bottomCenter";
  std::vector<StudioKeystrokeEvent> keystroke_events;
  std::wstring webcam_path;
  StudioWebcamConfig webcam;
  bool is_dark = false;
  int gif_fps = 15;
  int gif_max_width = 720;
};

class VideoStudioExporter {
 public:
  using ProgressCallback = std::function<void(double progress)>;

  VideoStudioExporter() = default;
  ~VideoStudioExporter() = default;

  VideoStudioExporter(const VideoStudioExporter&) = delete;
  VideoStudioExporter& operator=(const VideoStudioExporter&) = delete;

  bool ExportMp4(const StudioExportRecipe& recipe, ProgressCallback on_progress);
  bool ExportGif(const StudioExportRecipe& recipe, ProgressCallback on_progress);
  void Cancel();
  bool IsCancelled() const;

 private:
  std::atomic<bool> cancelled_{false};
};

#endif  // RUNNER_VIDEO_STUDIO_EXPORTER_H_
