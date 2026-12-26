// Gene - Dec, 26, 2026: native Windows Media Foundation H.264 screen and area recorder
#pragma once

#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <wrl/client.h>

#include <memory>
#include <string>

#include "win_capture_internal.h"

namespace snipsnap_win {

Microsoft::WRL::ComPtr<IMFAttributes> CreateHardwareMfAttributes(
    bool enable_video_proc);

bool StartWinRecordingSession(
    const std::wstring& target_path, const std::wstring& thumbnail_path, int x,
    int y, int width, int height, int fps, bool record_audio,
    const std::string& mic_device_id, bool record_system_audio,
    bool record_cursor, bool highlight_clicks, int countdown_seconds,
    bool record_keystrokes = false, bool record_webcam = false,
    const std::string& webcam_device_id = "",
    const std::wstring& webcam_target_path = L"",
    bool webcam_mirrored = true);

void StopWinRecordingSession(bool cancel,
                             std::unique_ptr<CaptureMethodResult> result,
                             bool restore_window = true);

bool IsWinRecordingActive();
void SetWinRecordingPaused(bool paused);
void SetWinRecordingMicMuted(bool muted);
void ShutdownWinRecordingSession();

}  // namespace snipsnap_win
