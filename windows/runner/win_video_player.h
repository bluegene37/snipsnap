// Gene - Dec, 26, 2026: native Windows Media Foundation video editing and PixelBufferTexture player
#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "win_capture_internal.h"

namespace snipsnap_win {

bool ExtractVideoFrameAtMs(const std::wstring& video_path, int64_t timestamp_ms,
                           const std::wstring& out_png_path);
bool ExportVideoAsGifWic(const std::wstring& video_path,
                         const std::wstring& target_path, int64_t start_ms,
                         int64_t end_ms, int fps, int max_width);
int64_t QueryVideoDurationMs(const std::wstring& video_path);
bool PathsEqualInsensitive(const std::wstring& a, const std::wstring& b);
bool TranscodeVideoSegments(
    const std::wstring& src_path, const std::wstring& dst_path,
    const std::vector<std::pair<int64_t, int64_t>>& ranges_ms,
    int64_t* out_duration_ms);

void CreateWinVideoPlayerAsync(const std::wstring& video_path,
                               std::unique_ptr<CaptureMethodResult> result);
void PlayWinVideoPlayer(int64_t texture_id);
void PauseWinVideoPlayer(int64_t texture_id);
void SeekWinVideoPlayer(int64_t texture_id, int64_t position_ms);
void SetWinVideoPlayerVolume(int64_t texture_id, float volume);
void SetWinVideoPlayerMuted(int64_t texture_id, bool muted);
void SetWinVideoPlayerSpeed(int64_t texture_id, float speed);
void DisposeWinVideoPlayer(int64_t texture_id,
                           std::unique_ptr<CaptureMethodResult> result);
void ReleaseVideoPlayersForPath(const std::wstring& path,
                                std::function<void()> on_done);
void DestroyAllVideoPlayers();

}  // namespace snipsnap_win
