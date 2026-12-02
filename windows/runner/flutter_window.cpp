#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"
// Gene - Nov, 08, 2026: Included capture_handler.h to register native Windows screen capture, clipboard, and video recording handler.
#include "capture_handler.h"
// Gene - Dec, 01, 2026: Included crash_reporter.h for startup/teardown breadcrumbs.
#include "crash_reporter.h"
#include "ocr_handler.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {
  // Belt and braces alongside OnDestroy: by the time the base class's
  // destructor runs Destroy(), this derived override is already gone, so a
  // teardown that reaches the destructor without going through OnDestroy would
  // otherwise leave workers holding a live pointer to a dead engine.
  // ShutdownOcrHandler is idempotent.
  // Gene - Nov, 08, 2026: Tear down capture handler alongside OCR handler before engine destruction.
  // ShutdownOcrHandler();
  // Gene - Dec, 2, 2026: shut down OCR before the capture platform task queue so queued OCR replies drain in LIFO order
  // ShutdownCaptureHandler();
  // ShutdownOcrHandler();
  ShutdownOcrHandler();
  ShutdownCaptureHandler();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  // Gene - Nov, 08, 2026: Register native Windows capture handler on the FlutterEngine.
  // Gene - Dec, 01, 2026: Parent child Flutter view before RegisterCaptureHandler so FindMainAppHwnd resolves the top-level window instead of FLUTTERVIEW.
  // Old implementation:
  // RegisterPlugins(flutter_controller_->engine());
  // RegisterOcrHandler(flutter_controller_->engine());
  // RegisterPlugins(flutter_controller_->engine());
  // RegisterCaptureHandler(flutter_controller_->engine());
  // RegisterOcrHandler(flutter_controller_->engine());
  // SetChildContent(flutter_controller_->view()->GetNativeWindow());
  RecordCrashBreadcrumb("FlutterWindow::OnCreate");
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  RegisterCaptureHandler(flutter_controller_->engine());
  RegisterOcrHandler(flutter_controller_->engine());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // Must come before the controller is released: it owns the engine, and OCR
  // workers on other threads post their replies back through that engine.
  // After this returns, an in-flight worker drops its reply rather than
  // touching freed memory.
  // Gene - Nov, 08, 2026: Shutdown capture handler before releasing flutter_controller_.
  // ShutdownOcrHandler();
  // Gene - Dec, 2, 2026: shut down OCR before the capture platform task queue in LIFO order
  // ShutdownCaptureHandler();
  // ShutdownOcrHandler();
  ShutdownOcrHandler();
  ShutdownCaptureHandler();

  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Gene - Nov, 24, 2026: Route native hotkeys, tray events, close-to-tray, and single-instance show messages through capture_handler.
  LRESULT capture_res = 0;
  if (HandleCaptureWindowMessage(hwnd, message, wparam, lparam, &capture_res)) {
    return capture_res;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  // Gene - Dec, 01, 2026: Null-guard flutter_controller_ and engine() on WM_FONTCHANGE.
  // Old implementation:
  // switch (message) {
  //   case WM_FONTCHANGE:
  //     flutter_controller_->engine()->ReloadSystemFonts();
  //     break;
  // }
  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
