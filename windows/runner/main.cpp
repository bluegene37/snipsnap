#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <shobjidl.h>

// Gene - Dec, 01, 2026: Include crash_reporter.h to install native SEH + minidump + CRT abort handlers at startup.
#include "crash_reporter.h"
#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  //
  // This also serves as the platform thread's C++/WinRT apartment: an STA.
  // Do NOT add winrt::init_apartment() here — it is only a wrapper around this
  // same CoInitializeEx call, so a second one would just add an unbalanced
  // reference. Note that being an STA is why ocr_handler.cpp does all of its
  // blocking WinRT work on its own multi-threaded worker instead.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  // Gene - Dec, 01, 2026: Install native SEH + minidump + CRT abort crash reporter right after COM initialization.
  InstallCrashReporter();

  // Gene - Nov, 24, 2026: Enforce single-instance process guard and bring an already-running SnipSnap window to foreground on relaunch.
  HANDLE single_instance_mutex = ::CreateMutexW(
      nullptr, TRUE, L"Local\\dev.genexis.snipsnap.SingleInstance");
  if (single_instance_mutex != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    HWND existing = ::FindWindowW(L"FLUTTER_RUNNER_WIN32_WINDOW", L"SnipSnap");
    if (existing != nullptr) {
      DWORD existing_pid = 0;
      ::GetWindowThreadProcessId(existing, &existing_pid);
      if (existing_pid != 0) {
        ::AllowSetForegroundWindow(existing_pid);
      }
      UINT show_msg =
          ::RegisterWindowMessageW(L"dev.genexis.snipsnap.ShowWindow");
      if (show_msg != 0) {
        ::PostMessageW(existing, show_msg, 0, 0);
      }
    }
    ::CloseHandle(single_instance_mutex);
    ::CoUninitialize();
    return EXIT_SUCCESS;
  }

  // The Windows counterpart to the macOS bundle identifier. Shell features that
  // need a stable app identity - taskbar grouping and pinning, jump lists, toast
  // notifications - key off this rather than the executable path, and the
  // installer must declare the same string. Without it Windows derives an
  // identity from the exe path, so a reinstall to a different directory looks
  // like a different app.
  ::SetCurrentProcessExplicitAppUserModelID(L"dev.genexis.snipsnap");

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  // Gene - Dec, 01, 2026: Record startup breadcrumbs around main window creation and message pump.
  // Old implementation:
  // FlutterWindow window(project);
  // Win32Window::Point origin(10, 10);
  // Win32Window::Size size(1360, 850);
  // if (!window.Create(L"SnipSnap", origin, size)) {
  //   return EXIT_FAILURE;
  // }
  // window.SetQuitOnClose(true);
  //
  // ::MSG msg;
  // while (::GetMessage(&msg, nullptr, 0, 0)) {
  //   ::TranslateMessage(&msg);
  //   ::DispatchMessage(&msg);
  // }
  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1360, 850);
  RecordCrashBreadcrumb("wWinMain:window_create");
  if (!window.Create(L"SnipSnap", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  RecordCrashBreadcrumb("wWinMain:message_loop");
  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  // Gene - Nov, 24, 2026: Release single-instance mutex handle on clean exit.
  if (single_instance_mutex != nullptr) {
    ::CloseHandle(single_instance_mutex);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
