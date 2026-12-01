// Gene - Dec, 01, 2026: Zero-overhead native Windows SEH + CRT abort crash reporter and lock-free breadcrumb ring buffer.
#ifndef RUNNER_CRASH_REPORTER_H_
#define RUNNER_CRASH_REPORTER_H_

#include <string>

// Resolves %LOCALAPPDATA%\SnipSnap\logs, sets stack-overflow guarantee, and
// installs SetUnhandledExceptionFilter + C++ terminate/abort/invalid-param hooks.
void InstallCrashReporter();

// Records a short ASCII event tag into an in-memory lock-free 64-slot ring
// buffer (zero disk I/O and zero heap allocation during normal execution).
void RecordCrashBreadcrumb(const char* event);

// Returns the resolved UTF-8 logs directory path (e.g.
// C:\Users\<name>\AppData\Local\SnipSnap\logs), or empty if unavailable.
std::string GetCrashLogsDirectoryUtf8();

#endif  // RUNNER_CRASH_REPORTER_H_
