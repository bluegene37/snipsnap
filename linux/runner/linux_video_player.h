#ifndef FLUTTER_LINUX_VIDEO_PLAYER_H_
#define FLUTTER_LINUX_VIDEO_PLAYER_H_

#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>

#include <flutter_linux/flutter_linux.h>

struct PlayerState;

// Manages ffmpeg-backed FlPixelBufferTexture video players on Linux.
// All callbacks are marshaled onto the GLib main loop via g_idle_add.
class LinuxVideoPlayerManager {
 public:
  using ProgressCallback = std::function<void(int64_t texture_id,
                                              int64_t position_ms,
                                              bool is_playing)>;
  using CompletedCallback = std::function<void(int64_t texture_id)>;

  struct CreatedPlayerInfo {
    int64_t texture_id = 0;
    int width = 0;
    int height = 0;
    int64_t duration_ms = 0;
    bool has_audio = false;
    bool ok = false;
  };

  LinuxVideoPlayerManager(FlTextureRegistrar* registrar,
                          ProgressCallback on_progress,
                          CompletedCallback on_completed);
  ~LinuxVideoPlayerManager();

  LinuxVideoPlayerManager(const LinuxVideoPlayerManager&) = delete;
  LinuxVideoPlayerManager& operator=(const LinuxVideoPlayerManager&) = delete;

  // Probes video dimensions/duration/fps, registers a texture, decodes the
  // poster frame, and returns metadata. Must be called on the GLib main thread.
  CreatedPlayerInfo CreatePlayer(const std::string& video_path);

  bool Play(int64_t texture_id);
  bool Pause(int64_t texture_id);
  bool Seek(int64_t texture_id, int64_t position_ms);
  bool SetVolume(int64_t texture_id, double volume);
  bool SetMuted(int64_t texture_id, bool muted);
  bool SetSpeed(int64_t texture_id, double speed);

  // Stops the worker thread, reaps ffmpeg, and unregisters the texture.
  void Dispose(int64_t texture_id);

  // Disposes all active players referencing the given file path.
  void ReleaseForPath(const std::string& path);

  // Disposes every active player on shutdown.
  void DisposeAll();

 private:
  std::shared_ptr<PlayerState> FindPlayer(int64_t texture_id);
  void StopAndUnregisterPlayer(const std::shared_ptr<PlayerState>& state);

  FlTextureRegistrar* registrar_ = nullptr;
  ProgressCallback on_progress_;
  CompletedCallback on_completed_;
  std::mutex players_mutex_;
  std::map<int64_t, std::shared_ptr<PlayerState>> players_;
};

#endif  // FLUTTER_LINUX_VIDEO_PLAYER_H_
