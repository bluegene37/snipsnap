// Gene - Dec, 26, 2026: native Win32 interactive capture and recording selection overlay
#pragma once

#include <windows.h>

#include <memory>
#include <string>

#include "win_capture_internal.h"

namespace snipsnap_win {

int OverlayScalePx(int px, double scale);
RECT GetMonitorRectForScreenPoint(POINT screen_pt);
RECT GetCursorMonitorScreenRect();
void DrawRoundedPill(HDC hdc, const RECT& r, COLORREF fill, COLORREF border,
                     const std::wstring& label, COLORREF text_color,
                     int corner = 10);

void StartWin32InteractiveOverlay(
    const std::wstring& target_path, const std::string& initial_mode,
    int initial_fps, bool initial_record_mic,
    const std::string& initial_mic_id, bool initial_sys_audio,
    bool initial_cursor, bool initial_clicks, bool keep_main_window_hidden,
    std::unique_ptr<CaptureMethodResult> result);
void CloseInteractiveOverlay();
void InvalidateActiveOverlayWindows();

}  // namespace snipsnap_win
