// Gene - Dec, 26, 2026: ffmpeg-backed FlPixelBufferTexture video player for Linux
#include "linux_video_player.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <errno.h>
#include <fcntl.h>
#include <memory>
#include <poll.h>
#include <signal.h>
#include <sstream>
#include <sys/types.h>
#include <sys/wait.h>
#include <thread>
#include <unistd.h>
#include <utility>
#include <vector>

struct PlayerState {
  int64_t texture_id = 0;
  std::string video_path;
  int width = 0;
  int height = 0;
  int64_t duration_ms = 0;
  double fps = 30.0;
  bool has_audio = false;

  FlTextureRegistrar* registrar = nullptr;
  FlPixelBufferTexture* texture = nullptr;
  LinuxVideoPlayerManager::ProgressCallback on_progress;
  LinuxVideoPlayerManager::CompletedCallback on_completed;

  std::atomic<bool> alive{true};
  std::atomic<bool> playing{false};
  std::atomic<bool> stop_worker{false};
  std::atomic<bool> seek_pending{false};
  std::atomic<int64_t> seek_target_ms{0};
  std::atomic<int64_t> current_position_ms{0};
  std::atomic<double> speed{1.0};
  std::atomic<double> volume{1.0};
  std::atomic<bool> muted{false};

  std::mutex child_mutex;
  pid_t child_pid = -1;

  std::mutex ctrl_mutex;
  std::condition_variable ctrl_cv;

  // staging_buffer is filled by the decode worker under frame_mutex.
  // display_buffer is touched only inside copy_pixels on the render thread.
  std::mutex frame_mutex;
  std::vector<uint8_t> staging_buffer;
  uint32_t staging_width = 0;
  uint32_t staging_height = 0;
  bool has_new_frame = false;

  std::vector<uint8_t> display_buffer;
  uint32_t display_width = 0;
  uint32_t display_height = 0;
  std::array<uint8_t, 4> fallback_pixel{{0, 0, 0, 0}};

  std::thread worker;
};

// Gene - Dec, 30, 2026: define SNIPSNAP_TYPE_VIDEO_TEXTURE and use fl_pixel_buffer_texture_get_type() for GLib registration
#define SNIPSNAP_TYPE_VIDEO_TEXTURE (snipsnap_video_texture_get_type())

G_DECLARE_FINAL_TYPE(SnipSnapVideoTexture,
                     snipsnap_video_texture,
                     SNIPSNAP,
                     VIDEO_TEXTURE,
                     FlPixelBufferTexture)

struct _SnipSnapVideoTexture {
  FlPixelBufferTexture parent_instance;
  std::shared_ptr<PlayerState>* state_holder;
};

// G_DEFINE_TYPE(SnipSnapVideoTexture,
//               snipsnap_video_texture,
//               FL_TYPE_PIXEL_BUFFER_TEXTURE)
G_DEFINE_TYPE(SnipSnapVideoTexture,
              snipsnap_video_texture,
              fl_pixel_buffer_texture_get_type())

namespace {

constexpr int kMaxVideoDimension = 16384;
constexpr double kMinFps = 1.0;
constexpr double kMaxFps = 120.0;
constexpr int64_t kProgressIntervalMs = 100;
constexpr int kPollTimeoutMs = 50;

struct IdleFramePayload {
  std::shared_ptr<PlayerState> state;
  int64_t position_ms = 0;
  bool is_playing = false;
  bool mark_texture = true;
  bool notify_progress = false;
  bool notify_completed = false;
};

gboolean OnIdleUpdate(gpointer user_data) {
  std::unique_ptr<IdleFramePayload> payload(
      static_cast<IdleFramePayload*>(user_data));
  if (!payload || !payload->state || !payload->state->alive.load()) {
    return G_SOURCE_REMOVE;
  }

  const auto& state = payload->state;
  if (payload->mark_texture && state->registrar != nullptr &&
      state->texture != nullptr) {
    fl_texture_registrar_mark_texture_frame_available(
        state->registrar, FL_TEXTURE(state->texture));
  }
  if (payload->notify_progress && state->on_progress) {
    state->on_progress(state->texture_id, payload->position_ms,
                       payload->is_playing);
  }
  if (payload->notify_completed && state->on_completed) {
    state->on_completed(state->texture_id);
  }
  return G_SOURCE_REMOVE;
}

void PostIdleUpdate(const std::shared_ptr<PlayerState>& state,
                    int64_t position_ms,
                    bool is_playing,
                    bool mark_texture,
                    bool notify_progress,
                    bool notify_completed) {
  if (!state || !state->alive.load()) {
    return;
  }
  auto* payload = new IdleFramePayload{state,        position_ms,
                                       is_playing,   mark_texture,
                                       notify_progress, notify_completed};
  g_idle_add(OnIdleUpdate, payload);
}

std::string FormatSeconds(int64_t ms) {
  const double sec =
      static_cast<double>(std::max<int64_t>(0, ms)) / 1000.0;
  char buf[32];
  std::snprintf(buf, sizeof(buf), "%.3f", sec);
  return std::string(buf);
}

double ParseRateString(const std::string& raw) {
  if (raw.empty() || raw == "0/0" || raw == "N/A") {
    return 0.0;
  }
  const size_t slash = raw.find('/');
  if (slash != std::string::npos) {
    const double num = std::strtod(raw.substr(0, slash).c_str(), nullptr);
    const double den = std::strtod(raw.substr(slash + 1).c_str(), nullptr);
    if (den > 0.0 && num > 0.0) {
      return num / den;
    }
    return 0.0;
  }
  const double val = std::strtod(raw.c_str(), nullptr);
  return (val > 0.0) ? val : 0.0;
}

bool RunCommandCapture(const std::vector<std::string>& args,
                       std::string* stdout_out) {
  if (args.empty() || stdout_out == nullptr) {
    return false;
  }
  stdout_out->clear();

  int pipefd[2] = {-1, -1};
  if (pipe(pipefd) != 0) {
    return false;
  }

  // Build argv before fork so the child calls only async-signal-safe functions.
  std::vector<char*> argv;
  argv.reserve(args.size() + 1);
  for (const auto& arg : args) {
    argv.push_back(const_cast<char*>(arg.c_str()));
  }
  argv.push_back(nullptr);

  const pid_t pid = fork();
  if (pid < 0) {
    close(pipefd[0]);
    close(pipefd[1]);
    return false;
  }

  if (pid == 0) {
    close(pipefd[0]);
    if (dup2(pipefd[1], STDOUT_FILENO) < 0) {
      _exit(127);
    }
    close(pipefd[1]);
    const int devnull = open("/dev/null", O_WRONLY);
    if (devnull >= 0) {
      dup2(devnull, STDERR_FILENO);
      close(devnull);
    }
    execvp(argv[0], argv.data());
    _exit(127);
  }

  close(pipefd[1]);
  char buf[4096];
  for (;;) {
    const ssize_t n = read(pipefd[0], buf, sizeof(buf));
    if (n > 0) {
      stdout_out->append(buf, static_cast<size_t>(n));
    } else if (n == 0) {
      break;
    } else if (errno != EINTR) {
      break;
    }
  }
  close(pipefd[0]);

  int status = 0;
  while (waitpid(pid, &status, 0) < 0) {
    if (errno != EINTR) {
      return false;
    }
  }
  return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

bool ProbeVideoMetadata(const std::string& video_path,
                        int* width,
                        int* height,
                        int64_t* duration_ms,
                        double* fps,
                        bool* has_audio) {
  std::string out;
  const std::vector<std::string> v_args = {
      "ffprobe",
      "-v",
      "error",
      "-select_streams",
      "v:0",
      "-show_entries",
      "stream=width,height,r_frame_rate,avg_frame_rate,duration:format=duration",
      "-of",
      "default=noprint_wrappers=1",
      video_path};
  if (!RunCommandCapture(v_args, &out) || out.empty()) {
    return false;
  }

  int w = 0;
  int h = 0;
  double stream_dur = 0.0;
  double format_dur = 0.0;
  double avg_fps = 0.0;
  double r_fps = 0.0;
  bool seen_stream_dur = false;

  std::istringstream iss(out);
  std::string line;
  while (std::getline(iss, line)) {
    if (!line.empty() && line.back() == '\r') {
      line.pop_back();
    }
    const size_t eq = line.find('=');
    if (eq == std::string::npos) {
      continue;
    }
    const std::string key = line.substr(0, eq);
    const std::string val = line.substr(eq + 1);
    if (key == "width") {
      w = static_cast<int>(std::strtol(val.c_str(), nullptr, 10));
    } else if (key == "height") {
      h = static_cast<int>(std::strtol(val.c_str(), nullptr, 10));
    } else if (key == "avg_frame_rate") {
      avg_fps = ParseRateString(val);
    } else if (key == "r_frame_rate") {
      r_fps = ParseRateString(val);
    } else if (key == "duration" && val != "N/A") {
      const double parsed = std::strtod(val.c_str(), nullptr);
      if (!seen_stream_dur) {
        seen_stream_dur = true;
        if (parsed > 0.0) {
          stream_dur = parsed;
        }
      } else if (parsed > 0.0) {
        format_dur = parsed;
      }
    }
  }

  if (w <= 0 || h <= 0 || w > kMaxVideoDimension || h > kMaxVideoDimension) {
    return false;
  }

  double chosen_fps = (avg_fps > 0.0) ? avg_fps : r_fps;
  if (chosen_fps <= 0.0 || !std::isfinite(chosen_fps)) {
    chosen_fps = 30.0;
  }
  chosen_fps = std::clamp(chosen_fps, kMinFps, kMaxFps);

  const double dur_sec = (stream_dur > 0.0) ? stream_dur : format_dur;
  *width = w;
  *height = h;
  *duration_ms =
      (dur_sec > 0.0 && std::isfinite(dur_sec))
          ? static_cast<int64_t>(std::llround(dur_sec * 1000.0))
          : 0;
  *fps = chosen_fps;

  std::string a_out;
  const std::vector<std::string> a_args = {
      "ffprobe",
      "-v",
      "error",
      "-select_streams",
      "a:0",
      "-show_entries",
      "stream=codec_type",
      "-of",
      "default=noprint_wrappers=1:nokey=1",
      video_path};
  *has_audio =
      RunCommandCapture(a_args, &a_out) && (a_out.find("audio") != std::string::npos);
  return true;
}

bool SpawnFfmpegPipe(const std::vector<std::string>& args,
                     pid_t* out_pid,
                     int* out_read_fd) {
  int pipefd[2] = {-1, -1};
  if (pipe(pipefd) != 0) {
    return false;
  }

  std::vector<char*> argv;
  argv.reserve(args.size() + 1);
  for (const auto& arg : args) {
    argv.push_back(const_cast<char*>(arg.c_str()));
  }
  argv.push_back(nullptr);

  const pid_t pid = fork();
  if (pid < 0) {
    close(pipefd[0]);
    close(pipefd[1]);
    return false;
  }

  if (pid == 0) {
    close(pipefd[0]);
    if (dup2(pipefd[1], STDOUT_FILENO) < 0) {
      _exit(127);
    }
    close(pipefd[1]);
    const int devnull = open("/dev/null", O_WRONLY);
    if (devnull >= 0) {
      dup2(devnull, STDERR_FILENO);
      close(devnull);
    }
    execvp(argv[0], argv.data());
    _exit(127);
  }

  close(pipefd[1]);
  *out_pid = pid;
  *out_read_fd = pipefd[0];
  return true;
}

void ReapChild(const std::shared_ptr<PlayerState>& state,
               pid_t pid,
               int read_fd,
               bool send_sigterm) {
  if (send_sigterm && pid > 0) {
    kill(pid, SIGTERM);
  }
  if (read_fd >= 0) {
    close(read_fd);
  }
  if (pid > 0) {
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) {
      if (errno != EINTR) {
        break;
      }
    }
    if (state) {
      std::lock_guard<std::mutex> lk(state->child_mutex);
      if (state->child_pid == pid) {
        state->child_pid = -1;
      }
    }
  }
}

// Reads exact byte count unless EOF or interruption occurs.
// Returns 1 on full frame, 0 on clean EOF, -1 on worker interruption/error.
int ReadExactFrame(int fd,
                   uint8_t* dst,
                   size_t target_bytes,
                   const PlayerState& state) {
  size_t total = 0;
  while (total < target_bytes) {
    if (state.stop_worker.load() || state.seek_pending.load()) {
      return -1;
    }

    struct pollfd pfd{};
    pfd.fd = fd;
    pfd.events = POLLIN;
    const int pr = poll(&pfd, 1, kPollTimeoutMs);
    if (pr < 0) {
      if (errno == EINTR) {
        continue;
      }
      return -1;
    }
    if (pr == 0) {
      continue;
    }

    const ssize_t n = read(fd, dst + total, target_bytes - total);
    if (n > 0) {
      total += static_cast<size_t>(n);
    } else if (n == 0) {
      return (total == 0) ? 0 : -1;
    } else if (errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK) {
      return -1;
    }
  }
  return 1;
}

void PublishFrame(const std::shared_ptr<PlayerState>& state,
                  std::vector<uint8_t>& frame_buf,
                  int64_t pos_ms,
                  bool is_playing,
                  bool notify_progress) {
  {
    std::lock_guard<std::mutex> lk(state->frame_mutex);
    state->staging_buffer.swap(frame_buf);
    state->staging_width = static_cast<uint32_t>(state->width);
    state->staging_height = static_cast<uint32_t>(state->height);
    state->has_new_frame = true;
  }
  state->current_position_ms.store(pos_ms);
  PostIdleUpdate(state, pos_ms, is_playing, true, notify_progress, false);
}

bool DecodeSingleFrameAt(const std::shared_ptr<PlayerState>& state,
                         int64_t target_ms,
                         bool notify_progress) {
  const size_t frame_bytes = static_cast<size_t>(state->width) *
                             static_cast<size_t>(state->height) * 4u;
  const std::vector<std::string> args = {
      "ffmpeg",
      "-v",
      "error",
      "-ss",
      FormatSeconds(target_ms),
      "-i",
      state->video_path,
      "-frames:v",
      "1",
      "-f",
      "rawvideo",
      "-pix_fmt",
      "rgba",
      "-"};

  pid_t pid = -1;
  int read_fd = -1;
  if (!SpawnFfmpegPipe(args, &pid, &read_fd)) {
    return false;
  }
  {
    std::lock_guard<std::mutex> lk(state->child_mutex);
    state->child_pid = pid;
  }

  std::vector<uint8_t> buf(frame_bytes);
  const int rr = ReadExactFrame(read_fd, buf.data(), frame_bytes, *state);
  ReapChild(state, pid, read_fd, rr < 0);

  if (rr == 1) {
    PublishFrame(state, buf, target_ms, state->playing.load(), notify_progress);
    return true;
  }
  if (rr == 0 && notify_progress) {
    PostIdleUpdate(state, target_ms, state->playing.load(), false, true, false);
  }
  return false;
}

void PlayerWorkerLoop(std::shared_ptr<PlayerState> state) {
  const size_t frame_bytes = static_cast<size_t>(state->width) *
                             static_cast<size_t>(state->height) * 4u;
  std::vector<uint8_t> read_buf(frame_bytes);

  while (!state->stop_worker.load()) {
    if (state->seek_pending.exchange(false)) {
      const int64_t target_ms = state->seek_target_ms.load();
      state->current_position_ms.store(target_ms);
      if (!state->playing.load()) {
        DecodeSingleFrameAt(state, target_ms, true);
        continue;
      }
    }

    if (!state->playing.load()) {
      std::unique_lock<std::mutex> lk(state->ctrl_mutex);
      state->ctrl_cv.wait(lk, [&]() {
        return state->stop_worker.load() || state->playing.load() ||
               state->seek_pending.load();
      });
      continue;
    }

    const int64_t start_ms = state->current_position_ms.load();
    const std::vector<std::string> args = {
        "ffmpeg",
        "-v",
        "error",
        "-ss",
        FormatSeconds(start_ms),
        "-i",
        state->video_path,
        "-f",
        "rawvideo",
        "-pix_fmt",
        "rgba",
        "-"};

    pid_t pid = -1;
    int read_fd = -1;
    if (!SpawnFfmpegPipe(args, &pid, &read_fd)) {
      state->playing.store(false);
      PostIdleUpdate(state, start_ms, false, false, true, false);
      continue;
    }
    {
      std::lock_guard<std::mutex> lk(state->child_mutex);
      state->child_pid = pid;
    }

    int64_t frames_read = 0;
    auto next_frame_time = std::chrono::steady_clock::now();
    auto last_progress_time = next_frame_time;
    bool reached_eof = false;

    while (!state->stop_worker.load() && !state->seek_pending.load()) {
      if (!state->playing.load()) {
        std::unique_lock<std::mutex> lk(state->ctrl_mutex);
        state->ctrl_cv.wait(lk, [&]() {
          return state->stop_worker.load() || state->playing.load() ||
                 state->seek_pending.load();
        });
        next_frame_time = std::chrono::steady_clock::now();
        last_progress_time = next_frame_time;
        continue;
      }

      if (read_buf.size() != frame_bytes) {
        read_buf.resize(frame_bytes);
      }
      const int rr =
          ReadExactFrame(read_fd, read_buf.data(), frame_bytes, *state);
      if (rr == 0) {
        reached_eof = true;
        break;
      }
      if (rr < 0) {
        break;
      }

      const double spd = std::clamp(state->speed.load(), 0.25, 4.0);
      const int64_t interval_us =
          std::max<int64_t>(1000, static_cast<int64_t>(std::llround(
                                      1000000.0 / (state->fps * spd))));
      next_frame_time += std::chrono::microseconds(interval_us);

      const auto now = std::chrono::steady_clock::now();
      if (next_frame_time > now) {
        std::unique_lock<std::mutex> lk(state->ctrl_mutex);
        state->ctrl_cv.wait_until(lk, next_frame_time, [&]() {
          return state->stop_worker.load() || !state->playing.load() ||
                 state->seek_pending.load();
        });
        if (state->stop_worker.load() || state->seek_pending.load()) {
          break;
        }
      } else if (now - next_frame_time > std::chrono::milliseconds(250)) {
        next_frame_time = now;
      }

      ++frames_read;
      int64_t pos_ms =
          start_ms +
          static_cast<int64_t>(
              std::llround((static_cast<double>(frames_read) * 1000.0) /
                           state->fps));
      if (state->duration_ms > 0) {
        pos_ms = std::min(pos_ms, state->duration_ms);
      }

      bool notify_prog = false;
      const auto emit_now = std::chrono::steady_clock::now();
      if (std::chrono::duration_cast<std::chrono::milliseconds>(
              emit_now - last_progress_time)
              .count() >= kProgressIntervalMs) {
        last_progress_time = emit_now;
        notify_prog = true;
      }

      PublishFrame(state, read_buf, pos_ms, state->playing.load(), notify_prog);
    }

    const bool interrupted =
        state->stop_worker.load() || state->seek_pending.load();
    ReapChild(state, pid, read_fd, interrupted);

    if (reached_eof && !interrupted && state->alive.load()) {
      state->playing.store(false);
      const int64_t end_ms = (state->duration_ms > 0)
                                 ? state->duration_ms
                                 : state->current_position_ms.load();
      state->current_position_ms.store(end_ms);
      PostIdleUpdate(state, end_ms, false, false, true, true);
    }
  }
}

}  // namespace

static gboolean snipsnap_video_texture_copy_pixels(
    FlPixelBufferTexture* texture,
    const uint8_t** buffer,
    uint32_t* width,
    uint32_t* height,
    GError** error) {
  (void)error;
  SnipSnapVideoTexture* self = SNIPSNAP_VIDEO_TEXTURE(texture);
  if (self == nullptr || self->state_holder == nullptr ||
      !*self->state_holder) {
    static const std::array<uint8_t, 4> kEmptyPixel{{0, 0, 0, 0}};
    *buffer = kEmptyPixel.data();
    *width = 1;
    *height = 1;
    return TRUE;
  }

  const std::shared_ptr<PlayerState>& state = *self->state_holder;
  std::lock_guard<std::mutex> lk(state->frame_mutex);
  if (state->has_new_frame && !state->staging_buffer.empty()) {
    state->display_buffer.swap(state->staging_buffer);
    state->display_width = state->staging_width;
    state->display_height = state->staging_height;
    state->has_new_frame = false;
  }

  if (!state->display_buffer.empty() && state->display_width > 0 &&
      state->display_height > 0) {
    *buffer = state->display_buffer.data();
    *width = state->display_width;
    *height = state->display_height;
  } else {
    *buffer = state->fallback_pixel.data();
    *width = 1;
    *height = 1;
  }
  return TRUE;
}

static void snipsnap_video_texture_finalize(GObject* object) {
  SnipSnapVideoTexture* self = SNIPSNAP_VIDEO_TEXTURE(object);
  delete self->state_holder;
  self->state_holder = nullptr;
  G_OBJECT_CLASS(snipsnap_video_texture_parent_class)->finalize(object);
}

static void snipsnap_video_texture_class_init(
    SnipSnapVideoTextureClass* klass) {
  G_OBJECT_CLASS(klass)->finalize = snipsnap_video_texture_finalize;
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels =
      snipsnap_video_texture_copy_pixels;
}

static void snipsnap_video_texture_init(SnipSnapVideoTexture* self) {
  self->state_holder = nullptr;
}

LinuxVideoPlayerManager::LinuxVideoPlayerManager(
    FlTextureRegistrar* registrar,
    ProgressCallback on_progress,
    CompletedCallback on_completed)
    : registrar_(registrar),
      on_progress_(std::move(on_progress)),
      on_completed_(std::move(on_completed)) {
  if (registrar_ != nullptr) {
    g_object_ref(registrar_);
  }
}

LinuxVideoPlayerManager::~LinuxVideoPlayerManager() {
  DisposeAll();
  g_clear_object(&registrar_);
}

std::shared_ptr<PlayerState> LinuxVideoPlayerManager::FindPlayer(
    int64_t texture_id) {
  std::lock_guard<std::mutex> lk(players_mutex_);
  auto it = players_.find(texture_id);
  if (it == players_.end()) {
    return nullptr;
  }
  return it->second;
}

void LinuxVideoPlayerManager::StopAndUnregisterPlayer(
    const std::shared_ptr<PlayerState>& state) {
  if (!state) {
    return;
  }
  state->alive.store(false);
  state->playing.store(false);
  state->stop_worker.store(true);
  {
    std::lock_guard<std::mutex> lk(state->child_mutex);
    if (state->child_pid > 0) {
      kill(state->child_pid, SIGTERM);
    }
  }
  state->ctrl_cv.notify_all();
  if (state->worker.joinable()) {
    state->worker.join();
  }
  if (state->registrar != nullptr && state->texture != nullptr) {
    fl_texture_registrar_unregister_texture(state->registrar,
                                            FL_TEXTURE(state->texture));
    g_clear_object(&state->texture);
    state->registrar = nullptr;
  }
}

LinuxVideoPlayerManager::CreatedPlayerInfo
LinuxVideoPlayerManager::CreatePlayer(const std::string& video_path) {
  CreatedPlayerInfo info;
  if (registrar_ == nullptr || video_path.empty()) {
    return info;
  }

  int width = 0;
  int height = 0;
  int64_t duration_ms = 0;
  double fps = 30.0;
  bool has_audio = false;
  if (!ProbeVideoMetadata(video_path, &width, &height, &duration_ms, &fps,
                          &has_audio)) {
    return info;
  }

  auto state = std::make_shared<PlayerState>();
  state->video_path = video_path;
  state->width = width;
  state->height = height;
  state->duration_ms = duration_ms;
  state->fps = fps;
  state->has_audio = has_audio;
  state->registrar = registrar_;
  state->on_progress = on_progress_;
  state->on_completed = on_completed_;

  SnipSnapVideoTexture* texture = SNIPSNAP_VIDEO_TEXTURE(
      g_object_new(SNIPSNAP_TYPE_VIDEO_TEXTURE, nullptr));
  if (texture == nullptr) {
    return info;
  }
  texture->state_holder = new std::shared_ptr<PlayerState>(state);

  if (!fl_texture_registrar_register_texture(registrar_,
                                             FL_TEXTURE(texture))) {
    g_object_unref(texture);
    return info;
  }

  state->texture = FL_PIXEL_BUFFER_TEXTURE(texture);
  state->texture_id = fl_texture_get_id(FL_TEXTURE(texture));

  // Decode initial poster frame immediately so first render has valid pixels.
  DecodeSingleFrameAt(state, 0, false);

  state->worker = std::thread(PlayerWorkerLoop, state);

  {
    std::lock_guard<std::mutex> lk(players_mutex_);
    players_[state->texture_id] = state;
  }

  info.texture_id = state->texture_id;
  info.width = width;
  info.height = height;
  info.duration_ms = duration_ms;
  info.has_audio = has_audio;
  info.ok = true;
  return info;
}

bool LinuxVideoPlayerManager::Play(int64_t texture_id) {
  auto state = FindPlayer(texture_id);
  if (!state || !state->alive.load()) {
    return false;
  }
  if (state->duration_ms > 0 &&
      state->current_position_ms.load() >= state->duration_ms) {
    state->seek_target_ms.store(0);
    state->current_position_ms.store(0);
    state->seek_pending.store(true);
  }
  state->playing.store(true);
  state->ctrl_cv.notify_all();
  PostIdleUpdate(state, state->current_position_ms.load(), true, false, true,
                 false);
  return true;
}

bool LinuxVideoPlayerManager::Pause(int64_t texture_id) {
  auto state = FindPlayer(texture_id);
  if (!state || !state->alive.load()) {
    return false;
  }
  state->playing.store(false);
  state->ctrl_cv.notify_all();
  PostIdleUpdate(state, state->current_position_ms.load(), false, false, true,
                 false);
  return true;
}

bool LinuxVideoPlayerManager::Seek(int64_t texture_id, int64_t position_ms) {
  auto state = FindPlayer(texture_id);
  if (!state || !state->alive.load()) {
    return false;
  }
  int64_t clamped = std::max<int64_t>(0, position_ms);
  if (state->duration_ms > 0) {
    clamped = std::min(clamped, state->duration_ms);
  }
  state->seek_target_ms.store(clamped);
  state->current_position_ms.store(clamped);
  state->seek_pending.store(true);
  {
    std::lock_guard<std::mutex> lk(state->child_mutex);
    if (state->child_pid > 0) {
      kill(state->child_pid, SIGTERM);
    }
  }
  state->ctrl_cv.notify_all();
  return true;
}

bool LinuxVideoPlayerManager::SetVolume(int64_t texture_id, double volume) {
  auto state = FindPlayer(texture_id);
  if (!state || !state->alive.load()) {
    return false;
  }
  state->volume.store(std::clamp(volume, 0.0, 1.0));
  return true;
}

bool LinuxVideoPlayerManager::SetMuted(int64_t texture_id, bool muted) {
  auto state = FindPlayer(texture_id);
  if (!state || !state->alive.load()) {
    return false;
  }
  state->muted.store(muted);
  return true;
}

bool LinuxVideoPlayerManager::SetSpeed(int64_t texture_id, double speed) {
  auto state = FindPlayer(texture_id);
  if (!state || !state->alive.load()) {
    return false;
  }
  state->speed.store(std::clamp(speed, 0.25, 4.0));
  return true;
}

void LinuxVideoPlayerManager::Dispose(int64_t texture_id) {
  std::shared_ptr<PlayerState> state;
  {
    std::lock_guard<std::mutex> lk(players_mutex_);
    auto it = players_.find(texture_id);
    if (it == players_.end()) {
      return;
    }
    state = std::move(it->second);
    players_.erase(it);
  }
  StopAndUnregisterPlayer(state);
}

void LinuxVideoPlayerManager::ReleaseForPath(const std::string& path) {
  if (path.empty()) {
    return;
  }
  std::vector<int64_t> to_dispose;
  {
    std::lock_guard<std::mutex> lk(players_mutex_);
    for (const auto& entry : players_) {
      if (entry.second && entry.second->video_path == path) {
        to_dispose.push_back(entry.first);
      }
    }
  }
  for (int64_t tid : to_dispose) {
    Dispose(tid);
  }
}

void LinuxVideoPlayerManager::DisposeAll() {
  std::map<int64_t, std::shared_ptr<PlayerState>> snapshot;
  {
    std::lock_guard<std::mutex> lk(players_mutex_);
    snapshot.swap(players_);
  }
  for (const auto& entry : snapshot) {
    StopAndUnregisterPlayer(entry.second);
  }
}
