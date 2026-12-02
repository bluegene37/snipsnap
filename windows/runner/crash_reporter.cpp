// Gene - Dec, 01, 2026: Native Windows SEH + minidump + CRT abort crash reporter implementation.
#include "crash_reporter.h"

#include <windows.h>
#include <knownfolders.h>
#include <shlobj.h>

#pragma warning(push)
#pragma warning(disable : 4091)
#include <dbghelp.h>
#pragma warning(pop)

#include <atomic>
#include <csignal>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cwchar>
// Gene - Dec, 01, 2026: Use <eh.h> instead of <exception> so set_terminate works reliably when _HAS_EXCEPTIONS=0 is defined.
// Old implementation:
// #include <exception>
#include <eh.h>

#ifndef FLUTTER_VERSION
#define FLUTTER_VERSION "unknown"
#endif

namespace {

constexpr size_t kLogsPathCap = 1024;
constexpr size_t kBreadcrumbCount = 64;
constexpr size_t kBreadcrumbTextCap = 96;

constexpr DWORD kCustomCodeSigAbrt = 0xE0000001UL;
constexpr DWORD kCustomCodeTerminate = 0xE0000002UL;
constexpr DWORD kCustomCodePureCall = 0xE0000003UL;
constexpr DWORD kCustomCodeInvalidParam = 0xE0000004UL;

wchar_t g_logs_dir[kLogsPathCap] = {};
char g_logs_dir_utf8[kLogsPathCap * 3] = {};
std::atomic<bool> g_installed{false};
std::atomic<bool> g_crash_written{false};

// Gene - Dec, 02, 2026: Suppress MSVC C4324 intentional cache-line alignment padding warning on BreadcrumbSlot (treated as error under /WX).
// Old implementation:
// struct alignas(64) BreadcrumbSlot {
//   std::atomic<uint32_t> seq{0};
//   uint64_t tick_ms = 0;
//   DWORD tid = 0;
//   char text[kBreadcrumbTextCap] = {};
// };
#pragma warning(push)
#pragma warning(disable : 4324)
struct alignas(64) BreadcrumbSlot {
  std::atomic<uint32_t> seq{0};
  uint64_t tick_ms = 0;
  DWORD tid = 0;
  char text[kBreadcrumbTextCap] = {};
};
#pragma warning(pop)

struct BreadcrumbCopy {
  uint32_t seq = 0;
  uint64_t tick_ms = 0;
  DWORD tid = 0;
  char text[kBreadcrumbTextCap] = {};
};

BreadcrumbSlot g_breadcrumbs[kBreadcrumbCount];
std::atomic<uint32_t> g_breadcrumb_seq{0};

void CopyWideBounded(wchar_t* dst, size_t dst_cap, const wchar_t* src) {
  if (!dst || dst_cap == 0) return;
  if (!src) {
    dst[0] = L'\0';
    return;
  }
  size_t i = 0;
  while (i + 1 < dst_cap && src[i] != L'\0') {
    dst[i] = src[i];
    ++i;
  }
  dst[i] = L'\0';
}

void CopyAsciiBounded(char* dst, size_t dst_cap, const char* src) {
  if (!dst || dst_cap == 0) return;
  if (!src) {
    dst[0] = '\0';
    return;
  }
  size_t i = 0;
  while (i + 1 < dst_cap && src[i] != '\0') {
    char c = src[i];
    if (c == '\r' || c == '\n') c = ' ';
    dst[i] = c;
    ++i;
  }
  dst[i] = '\0';
}

void WideToUtf8Buffer(const wchar_t* wide, char* out, size_t out_cap) {
  if (!out || out_cap == 0) return;
  out[0] = '\0';
  if (!wide || wide[0] == L'\0') return;
  int len = ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, out,
                                  static_cast<int>(out_cap), nullptr, nullptr);
  if (len <= 0) {
    out[0] = '\0';
  }
}

void ResolveAndCreateLogsDirectory() {
  wchar_t base_dir[kLogsPathCap] = {};

  PWSTR raw_local = nullptr;
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr,
                                       &raw_local)) &&
      raw_local) {
    CopyWideBounded(base_dir, kLogsPathCap, raw_local);
    ::CoTaskMemFree(raw_local);
  }

  if (base_dir[0] == L'\0') {
    DWORD got = ::GetEnvironmentVariableW(L"LOCALAPPDATA", base_dir,
                                          static_cast<DWORD>(kLogsPathCap));
    if (got == 0 || got >= kLogsPathCap) {
      base_dir[0] = L'\0';
    }
  }

  if (base_dir[0] == L'\0') {
    DWORD got = ::GetTempPathW(static_cast<DWORD>(kLogsPathCap), base_dir);
    if (got == 0 || got >= kLogsPathCap) {
      CopyWideBounded(base_dir, kLogsPathCap, L".");
    }
  }

  // Trim trailing slash if any.
  size_t base_len = ::wcslen(base_dir);
  while (base_len > 1 &&
         (base_dir[base_len - 1] == L'\\' || base_dir[base_len - 1] == L'/')) {
    base_dir[base_len - 1] = L'\0';
    --base_len;
  }

  // Gene - Dec, 01, 2026: Use _snwprintf_s(..., _TRUNCATE, ...) so oversized paths never trigger InvalidParameterHandler.
  // Old implementation:
  // wchar_t app_dir[kLogsPathCap] = {};
  // if (::swprintf_s(app_dir, kLogsPathCap, L"%ls\\SnipSnap", base_dir) > 0) {
  //   ::CreateDirectoryW(app_dir, nullptr);
  //   wchar_t logs_dir[kLogsPathCap] = {};
  //   if (::swprintf_s(logs_dir, kLogsPathCap, L"%ls\\logs", app_dir) > 0) {
  //     ::CreateDirectoryW(logs_dir, nullptr);
  //     CopyWideBounded(g_logs_dir, kLogsPathCap, logs_dir);
  //     WideToUtf8Buffer(g_logs_dir, g_logs_dir_utf8, sizeof(g_logs_dir_utf8));
  //   }
  // }
  // Gene - Dec, 2, 2026: resolve the real LocalCache logs path on Store MSIX builds so explorer opens the actual crash folder
  // Old implementation:
  // wchar_t app_dir[kLogsPathCap] = {};
  // if (::_snwprintf_s(app_dir, kLogsPathCap, _TRUNCATE, L"%ls\\SnipSnap",
  //                    base_dir) > 0) {
  //   ::CreateDirectoryW(app_dir, nullptr);
  //   wchar_t logs_dir[kLogsPathCap] = {};
  //   if (::_snwprintf_s(logs_dir, kLogsPathCap, _TRUNCATE, L"%ls\\logs",
  //                      app_dir) > 0) {
  //     ::CreateDirectoryW(logs_dir, nullptr);
  //     CopyWideBounded(g_logs_dir, kLogsPathCap, logs_dir);
  //     WideToUtf8Buffer(g_logs_dir, g_logs_dir_utf8, sizeof(g_logs_dir_utf8));
  //   }
  // }
  HMODULE kernel32 = ::GetModuleHandleW(L"kernel32.dll");
  if (kernel32) {
    using GetCurrentPackageFamilyNameFn = LONG(WINAPI*)(UINT32*, PWSTR);
    auto get_family_name = reinterpret_cast<GetCurrentPackageFamilyNameFn>(
        ::GetProcAddress(kernel32, "GetCurrentPackageFamilyName"));
    if (get_family_name) {
      wchar_t family_name[128] = {};
      UINT32 family_len = static_cast<UINT32>(_countof(family_name));
      if (get_family_name(&family_len, family_name) == ERROR_SUCCESS &&
          family_name[0] != L'\0') {
        wchar_t pkg_logs_dir[kLogsPathCap] = {};
        if (::_snwprintf_s(pkg_logs_dir, kLogsPathCap, _TRUNCATE,
                           L"%ls\\Packages\\%ls\\LocalCache\\Local\\SnipSnap\\logs",
                           base_dir, family_name) > 0) {
          int dir_res = ::SHCreateDirectoryExW(nullptr, pkg_logs_dir, nullptr);
          if (dir_res == ERROR_SUCCESS || dir_res == ERROR_ALREADY_EXISTS) {
            CopyWideBounded(g_logs_dir, kLogsPathCap, pkg_logs_dir);
            WideToUtf8Buffer(g_logs_dir, g_logs_dir_utf8,
                             sizeof(g_logs_dir_utf8));
            return;
          }
        }
      }
    }
  }

  wchar_t app_dir[kLogsPathCap] = {};
  if (::_snwprintf_s(app_dir, kLogsPathCap, _TRUNCATE, L"%ls\\SnipSnap",
                     base_dir) > 0) {
    ::CreateDirectoryW(app_dir, nullptr);
    wchar_t logs_dir[kLogsPathCap] = {};
    if (::_snwprintf_s(logs_dir, kLogsPathCap, _TRUNCATE, L"%ls\\logs",
                       app_dir) > 0) {
      ::CreateDirectoryW(logs_dir, nullptr);
      CopyWideBounded(g_logs_dir, kLogsPathCap, logs_dir);
      WideToUtf8Buffer(g_logs_dir, g_logs_dir_utf8, sizeof(g_logs_dir_utf8));
    }
  }
}

void WriteRawBytes(HANDLE file, const char* text, size_t len) {
  if (file == INVALID_HANDLE_VALUE || !text || len == 0) return;
  size_t offset = 0;
  while (offset < len) {
    DWORD chunk = static_cast<DWORD>(
        (len - offset) > 65536 ? 65536 : (len - offset));
    DWORD written = 0;
    if (!::WriteFile(file, text + offset, chunk, &written, nullptr) ||
        written == 0) {
      break;
    }
    offset += written;
  }
}

void WriteFmt(HANDLE file, const char* fmt, ...) {
  if (file == INVALID_HANDLE_VALUE || !fmt) return;
  char buf[1024];
  va_list args;
  va_start(args, fmt);
  int n = std::vsnprintf(buf, sizeof(buf), fmt, args);
  va_end(args);
  if (n <= 0) return;
  size_t len = static_cast<size_t>(n);
  if (len >= sizeof(buf)) {
    len = sizeof(buf) - 1;
  }
  WriteRawBytes(file, buf, len);
}

const char* ExceptionCodeName(DWORD code) {
  switch (code) {
    case EXCEPTION_ACCESS_VIOLATION:
      return "ACCESS_VIOLATION";
    case EXCEPTION_IN_PAGE_ERROR:
      return "IN_PAGE_ERROR";
    case EXCEPTION_STACK_OVERFLOW:
      return "STACK_OVERFLOW";
    case EXCEPTION_ILLEGAL_INSTRUCTION:
      return "ILLEGAL_INSTRUCTION";
    case EXCEPTION_INT_DIVIDE_BY_ZERO:
      return "INT_DIVIDE_BY_ZERO";
    case EXCEPTION_ARRAY_BOUNDS_EXCEEDED:
      return "ARRAY_BOUNDS_EXCEEDED";
    case EXCEPTION_DATATYPE_MISALIGNMENT:
      return "DATATYPE_MISALIGNMENT";
    case EXCEPTION_GUARD_PAGE:
      return "GUARD_PAGE_VIOLATION";
    case EXCEPTION_BREAKPOINT:
      return "BREAKPOINT";
    case 0xC0000409UL:
      return "STATUS_STACK_BUFFER_OVERRUN";
    case 0xE06D7363UL:
      return "MSVC_CPP_EXCEPTION";
    case kCustomCodeSigAbrt:
      return "SIGABRT";
    case kCustomCodeTerminate:
      return "STD_TERMINATE";
    case kCustomCodePureCall:
      return "CRT_PURECALL";
    case kCustomCodeInvalidParam:
      return "CRT_INVALID_PARAMETER";
    default:
      return "UNKNOWN_EXCEPTION";
  }
}

void FormatAddressModule(DWORD64 addr, char* out_buf, size_t out_cap) {
  if (!out_buf || out_cap == 0) return;
  out_buf[0] = '\0';
  if (addr == 0) {
    CopyAsciiBounded(out_buf, out_cap, "<null>");
    return;
  }

  HMODULE mod = nullptr;
  if (::GetModuleHandleExW(
          GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS |
              GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
          reinterpret_cast<LPCWSTR>(static_cast<uintptr_t>(addr)), &mod) &&
      mod) {
    wchar_t mod_path[kLogsPathCap] = {};
    DWORD n = ::GetModuleFileNameW(mod, mod_path,
                                   static_cast<DWORD>(kLogsPathCap));
    if (n > 0 && n < kLogsPathCap) {
      const wchar_t* base = mod_path;
      for (const wchar_t* p = mod_path; *p != L'\0'; ++p) {
        if (*p == L'\\' || *p == L'/') {
          base = p + 1;
        }
      }
      char mod_utf8[256] = {};
      WideToUtf8Buffer(base, mod_utf8, sizeof(mod_utf8));
      uint64_t offset = static_cast<uint64_t>(addr) -
                        static_cast<uint64_t>(reinterpret_cast<uintptr_t>(mod));
      std::snprintf(out_buf, out_cap, "%s+0x%llX",
                    mod_utf8[0] ? mod_utf8 : "<module>",
                    static_cast<unsigned long long>(offset));
      return;
    }
  }
  std::snprintf(out_buf, out_cap, "0x%016llX",
                static_cast<unsigned long long>(addr));
}

void WriteBreadcrumbsSection(HANDLE file) {
  BreadcrumbCopy items[kBreadcrumbCount];
  size_t count = 0;

  for (size_t i = 0; i < kBreadcrumbCount; ++i) {
    uint32_t s1 = g_breadcrumbs[i].seq.load(std::memory_order_acquire);
    if (s1 == 0) continue;
    BreadcrumbCopy c;
    c.seq = s1;
    c.tick_ms = g_breadcrumbs[i].tick_ms;
    c.tid = g_breadcrumbs[i].tid;
    CopyAsciiBounded(c.text, kBreadcrumbTextCap, g_breadcrumbs[i].text);
    uint32_t s2 = g_breadcrumbs[i].seq.load(std::memory_order_acquire);
    if (s1 == s2 && c.text[0] != '\0') {
      items[count++] = c;
    }
  }

  // Insertion sort chronologically by monotonic sequence number.
  for (size_t i = 1; i < count; ++i) {
    BreadcrumbCopy key = items[i];
    size_t j = i;
    while (j > 0 && items[j - 1].seq > key.seq) {
      items[j] = items[j - 1];
      --j;
    }
    items[j] = key;
  }

  WriteFmt(file, "\n=== Recent Native/Dart Breadcrumbs (%zu) ===\n", count);
  for (size_t i = 0; i < count; ++i) {
    WriteFmt(file, "  #%u [tick=%llu ms tid=%lu] %s\n", items[i].seq,
             static_cast<unsigned long long>(items[i].tick_ms),
             static_cast<unsigned long>(items[i].tid), items[i].text);
  }
}

void WriteStackTraceSection(HANDLE file, EXCEPTION_POINTERS* ep) {
  WriteFmt(file, "\n=== Call Stack ===\n");

  HMODULE dbghelp = ::LoadLibraryW(L"dbghelp.dll");
  using SymSetOptionsFn = decltype(&::SymSetOptions);
  using SymInitializeFn = decltype(&::SymInitialize);
  using SymCleanupFn = decltype(&::SymCleanup);
  using SymFromAddrFn = decltype(&::SymFromAddr);
  using SymGetLineFromAddr64Fn = decltype(&::SymGetLineFromAddr64);
  using StackWalk64Fn = decltype(&::StackWalk64);
  using SymFunctionTableAccess64Fn = decltype(&::SymFunctionTableAccess64);
  using SymGetModuleBase64Fn = decltype(&::SymGetModuleBase64);

  SymSetOptionsFn sym_set_options = nullptr;
  SymInitializeFn sym_init = nullptr;
  SymCleanupFn sym_cleanup = nullptr;
  SymFromAddrFn sym_from_addr = nullptr;
  SymGetLineFromAddr64Fn sym_get_line = nullptr;
  StackWalk64Fn stack_walk = nullptr;
  SymFunctionTableAccess64Fn sym_ft_access = nullptr;
  SymGetModuleBase64Fn sym_mod_base = nullptr;

  bool syms_ready = false;
  HANDLE proc = ::GetCurrentProcess();
  if (dbghelp) {
    sym_set_options = reinterpret_cast<SymSetOptionsFn>(
        ::GetProcAddress(dbghelp, "SymSetOptions"));
    sym_init = reinterpret_cast<SymInitializeFn>(
        ::GetProcAddress(dbghelp, "SymInitialize"));
    sym_cleanup = reinterpret_cast<SymCleanupFn>(
        ::GetProcAddress(dbghelp, "SymCleanup"));
    sym_from_addr = reinterpret_cast<SymFromAddrFn>(
        ::GetProcAddress(dbghelp, "SymFromAddr"));
    sym_get_line = reinterpret_cast<SymGetLineFromAddr64Fn>(
        ::GetProcAddress(dbghelp, "SymGetLineFromAddr64"));
    stack_walk = reinterpret_cast<StackWalk64Fn>(
        ::GetProcAddress(dbghelp, "StackWalk64"));
    sym_ft_access = reinterpret_cast<SymFunctionTableAccess64Fn>(
        ::GetProcAddress(dbghelp, "SymFunctionTableAccess64"));
    sym_mod_base = reinterpret_cast<SymGetModuleBase64Fn>(
        ::GetProcAddress(dbghelp, "SymGetModuleBase64"));

    if (sym_init) {
      if (sym_set_options) {
        sym_set_options(SYMOPT_UNDNAME | SYMOPT_DEFERRED_LOADS |
                        SYMOPT_LOAD_LINES);
      }
      // Gene - Dec, 01, 2026: Check Win32 BOOL against FALSE instead of strict TRUE equality.
      // Old implementation:
      // syms_ready = (sym_init(proc, nullptr, TRUE) == TRUE);
      syms_ready = (sym_init(proc, nullptr, TRUE) != FALSE);
    }
  }

  auto log_frame = [&](int index, DWORD64 pc) {
    char mod_buf[320] = {};
    FormatAddressModule(pc, mod_buf, sizeof(mod_buf));

    char sym_part[320] = {};
    if (syms_ready && sym_from_addr) {
      alignas(SYMBOL_INFO) uint8_t sym_storage[sizeof(SYMBOL_INFO) + 256] = {};
      auto* sym = reinterpret_cast<SYMBOL_INFO*>(sym_storage);
      sym->SizeOfStruct = sizeof(SYMBOL_INFO);
      sym->MaxNameLen = 255;
      DWORD64 disp = 0;
      if (sym_from_addr(proc, pc, &disp, sym)) {
        IMAGEHLP_LINE64 line_info = {};
        line_info.SizeOfStruct = sizeof(IMAGEHLP_LINE64);
        DWORD line_disp = 0;
        if (sym_get_line && sym_get_line(proc, pc, &line_disp, &line_info) &&
            line_info.FileName) {
          std::snprintf(sym_part, sizeof(sym_part), " | %s+0x%llX (%s:%lu)",
                        sym->Name, static_cast<unsigned long long>(disp),
                        line_info.FileName,
                        static_cast<unsigned long>(line_info.LineNumber));
        } else {
          std::snprintf(sym_part, sizeof(sym_part), " | %s+0x%llX", sym->Name,
                        static_cast<unsigned long long>(disp));
        }
      }
    }

    WriteFmt(file, "  #%02d 0x%016llX (%s)%s\n", index,
             static_cast<unsigned long long>(pc), mod_buf, sym_part);
  };

  bool walked = false;
  if (ep && ep->ContextRecord && stack_walk && sym_ft_access && sym_mod_base) {
    CONTEXT walk_ctx = *ep->ContextRecord;
    STACKFRAME64 frame = {};
    DWORD machine_type = 0;
#if defined(_M_AMD64) || defined(_M_X64)
    machine_type = IMAGE_FILE_MACHINE_AMD64;
    frame.AddrPC.Offset = walk_ctx.Rip;
    frame.AddrPC.Mode = AddrModeFlat;
    frame.AddrFrame.Offset = walk_ctx.Rbp;
    frame.AddrFrame.Mode = AddrModeFlat;
    frame.AddrStack.Offset = walk_ctx.Rsp;
    frame.AddrStack.Mode = AddrModeFlat;
#elif defined(_M_ARM64)
    machine_type = IMAGE_FILE_MACHINE_ARM64;
    frame.AddrPC.Offset = walk_ctx.Pc;
    frame.AddrPC.Mode = AddrModeFlat;
    frame.AddrFrame.Offset = walk_ctx.Fp;
    frame.AddrFrame.Mode = AddrModeFlat;
    frame.AddrStack.Offset = walk_ctx.Sp;
    frame.AddrStack.Mode = AddrModeFlat;
#endif
    if (machine_type != 0) {
      HANDLE thread = ::GetCurrentThread();
      for (int i = 0; i < 32; ++i) {
        if (!stack_walk(machine_type, proc, thread, &frame, &walk_ctx, nullptr,
                        sym_ft_access, sym_mod_base, nullptr)) {
          break;
        }
        if (frame.AddrPC.Offset == 0) break;
        log_frame(i, frame.AddrPC.Offset);
        walked = true;
      }
    }
  }

  if (!walked) {
    void* addrs[32] = {};
    USHORT n = ::CaptureStackBackTrace(0, 32, addrs, nullptr);
    for (USHORT i = 0; i < n; ++i) {
      log_frame(static_cast<int>(i),
                static_cast<DWORD64>(reinterpret_cast<uintptr_t>(addrs[i])));
    }
  }

  if (syms_ready && sym_cleanup) {
    sym_cleanup(proc);
  }
  if (dbghelp) {
    ::FreeLibrary(dbghelp);
  }
}

void WriteMiniDumpFile(const wchar_t* dmp_path, EXCEPTION_POINTERS* ep) {
  if (!dmp_path || dmp_path[0] == L'\0') return;
  HMODULE dbghelp = ::LoadLibraryW(L"dbghelp.dll");
  if (!dbghelp) return;

  using MiniDumpWriteDumpFn = decltype(&::MiniDumpWriteDump);
  auto dump_fn = reinterpret_cast<MiniDumpWriteDumpFn>(
      ::GetProcAddress(dbghelp, "MiniDumpWriteDump"));
  if (dump_fn) {
    HANDLE file = ::CreateFileW(dmp_path, GENERIC_WRITE, 0, nullptr,
                                CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file != INVALID_HANDLE_VALUE) {
      MINIDUMP_EXCEPTION_INFORMATION mei = {};
      mei.ThreadId = ::GetCurrentThreadId();
      mei.ExceptionPointers = ep;
      mei.ClientPointers = FALSE;
      const MINIDUMP_TYPE dump_type = static_cast<MINIDUMP_TYPE>(
          MiniDumpNormal | MiniDumpWithThreadInfo |
          MiniDumpWithUnloadedModules);
      dump_fn(::GetCurrentProcess(), ::GetCurrentProcessId(), file, dump_type,
              ep ? &mei : nullptr, nullptr, nullptr);
      ::FlushFileBuffers(file);
      ::CloseHandle(file);
    }
  }
  ::FreeLibrary(dbghelp);
}

void WriteCrashReport(const char* kind, EXCEPTION_POINTERS* ep) {
  if (g_crash_written.exchange(true, std::memory_order_acq_rel)) {
    return;
  }

  if (g_logs_dir[0] == L'\0') {
    ResolveAndCreateLogsDirectory();
  }
  if (g_logs_dir[0] == L'\0') {
    return;
  }

  SYSTEMTIME st = {};
  ::GetLocalTime(&st);
  DWORD pid = ::GetCurrentProcessId();
  DWORD tid = ::GetCurrentThreadId();

  // Gene - Dec, 01, 2026: Use _snwprintf_s(..., _TRUNCATE, ...) in WriteCrashReport to prevent recursive invalid-parameter termination on long paths.
  // Old implementation:
  // wchar_t log_path[kLogsPathCap] = {};
  // wchar_t dmp_path[kLogsPathCap] = {};
  // ::swprintf_s(log_path, kLogsPathCap,
  //              L"%ls\\crash_%04u%02u%02u_%02u%02u%02u_pid%lu.log", g_logs_dir,
  //              st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond,
  //              static_cast<unsigned long>(pid));
  // ::swprintf_s(dmp_path, kLogsPathCap,
  //              L"%ls\\crash_%04u%02u%02u_%02u%02u%02u_pid%lu.dmp", g_logs_dir,
  //              st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond,
  //              static_cast<unsigned long>(pid));
  wchar_t log_path[kLogsPathCap] = {};
  wchar_t dmp_path[kLogsPathCap] = {};
  ::_snwprintf_s(log_path, kLogsPathCap, _TRUNCATE,
                 L"%ls\\crash_%04u%02u%02u_%02u%02u%02u_pid%lu.log", g_logs_dir,
                 st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond,
                 static_cast<unsigned long>(pid));
  ::_snwprintf_s(dmp_path, kLogsPathCap, _TRUNCATE,
                 L"%ls\\crash_%04u%02u%02u_%02u%02u%02u_pid%lu.dmp", g_logs_dir,
                 st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond,
                 static_cast<unsigned long>(pid));

  HANDLE log_file = ::CreateFileW(log_path, GENERIC_WRITE, FILE_SHARE_READ,
                                  nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL,
                                  nullptr);
  if (log_file != INVALID_HANDLE_VALUE) {
    WriteFmt(log_file, "=== SnipSnap Windows Crash Report ===\n");
    WriteFmt(log_file, "AppVersion: %s\n", FLUTTER_VERSION);
    WriteFmt(log_file, "Timestamp:  %04u-%02u-%02u %02u:%02u:%02u.%03u\n",
             st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond,
             st.wMilliseconds);
    WriteFmt(log_file, "Kind:       %s\n", kind ? kind : "UNKNOWN");
    WriteFmt(log_file, "ProcessId:  %lu\n", static_cast<unsigned long>(pid));
    WriteFmt(log_file, "ThreadId:   %lu\n", static_cast<unsigned long>(tid));

    if (ep && ep->ExceptionRecord) {
      const EXCEPTION_RECORD* rec = ep->ExceptionRecord;
      DWORD64 fault_addr = static_cast<DWORD64>(
          reinterpret_cast<uintptr_t>(rec->ExceptionAddress));
      char fault_mod[320] = {};
      FormatAddressModule(fault_addr, fault_mod, sizeof(fault_mod));
      WriteFmt(log_file, "Exception:  0x%08lX (%s)\n",
               static_cast<unsigned long>(rec->ExceptionCode),
               ExceptionCodeName(rec->ExceptionCode));
      WriteFmt(log_file, "FaultAddr:  0x%016llX (%s)\n",
               static_cast<unsigned long long>(fault_addr), fault_mod);

      if ((rec->ExceptionCode == EXCEPTION_ACCESS_VIOLATION ||
           rec->ExceptionCode == EXCEPTION_IN_PAGE_ERROR) &&
          rec->NumberParameters >= 2) {
        const ULONG_PTR op = rec->ExceptionInformation[0];
        const char* op_name = (op == 0)   ? "READ"
                              : (op == 1) ? "WRITE"
                              : (op == 8) ? "DEP_EXECUTE"
                                          : "ACCESS";
        WriteFmt(log_file, "AccessType: %s at 0x%016llX\n", op_name,
                 static_cast<unsigned long long>(rec->ExceptionInformation[1]));
      }
    }

    char dmp_utf8[kLogsPathCap * 3] = {};
    WideToUtf8Buffer(dmp_path, dmp_utf8, sizeof(dmp_utf8));
    WriteFmt(log_file, "Minidump:   %s\n", dmp_utf8);

    WriteBreadcrumbsSection(log_file);
    WriteStackTraceSection(log_file, ep);

    ::FlushFileBuffers(log_file);
    ::CloseHandle(log_file);
  }

  WriteMiniDumpFile(dmp_path, ep);
}

void ReportSyntheticCrash(const char* kind, DWORD code) {
  CONTEXT ctx = {};
  ::RtlCaptureContext(&ctx);
  EXCEPTION_RECORD rec = {};
  rec.ExceptionCode = code;
#if defined(_M_AMD64) || defined(_M_X64)
  rec.ExceptionAddress = reinterpret_cast<PVOID>(static_cast<uintptr_t>(ctx.Rip));
#elif defined(_M_ARM64)
  rec.ExceptionAddress = reinterpret_cast<PVOID>(static_cast<uintptr_t>(ctx.Pc));
#endif
  EXCEPTION_POINTERS ep = {&rec, &ctx};
  WriteCrashReport(kind, &ep);
}

LONG WINAPI UnhandledExceptionHandler(EXCEPTION_POINTERS* ep) {
  WriteCrashReport("SEH_UNHANDLED_EXCEPTION", ep);
  return EXCEPTION_CONTINUE_SEARCH;
}

void __cdecl TerminateHandler() {
  ReportSyntheticCrash("STD_TERMINATE", kCustomCodeTerminate);
  std::signal(SIGABRT, SIG_DFL);
  std::abort();
}

void __cdecl PureCallHandler() {
  ReportSyntheticCrash("CRT_PURECALL", kCustomCodePureCall);
  std::signal(SIGABRT, SIG_DFL);
  std::abort();
}

void __cdecl InvalidParameterHandler(const wchar_t* /*expression*/,
                                     const wchar_t* /*function*/,
                                     const wchar_t* /*file*/,
                                     unsigned int /*line*/,
                                     uintptr_t /*reserved*/) {
  ReportSyntheticCrash("CRT_INVALID_PARAMETER", kCustomCodeInvalidParam);
  std::signal(SIGABRT, SIG_DFL);
  std::abort();
}

void __cdecl AbortSignalHandler(int /*sig*/) {
  std::signal(SIGABRT, SIG_DFL);
  ReportSyntheticCrash("SIGABRT", kCustomCodeSigAbrt);
}

}  // namespace

void InstallCrashReporter() {
  if (g_installed.exchange(true, std::memory_order_acq_rel)) {
    return;
  }

  ResolveAndCreateLogsDirectory();

  // Guarantee spare stack space so stack overflows can still write crash logs.
  ULONG guarantee_bytes = 32768;
  ::SetThreadStackGuarantee(&guarantee_bytes);

  ::SetUnhandledExceptionFilter(UnhandledExceptionHandler);
  // Gene - Dec, 01, 2026: Call CRT ::set_terminate from <eh.h> instead of std::set_terminate when _HAS_EXCEPTIONS=0 is active.
  // Old implementation:
  // std::set_terminate(TerminateHandler);
  ::set_terminate(TerminateHandler);
  _set_purecall_handler(PureCallHandler);
  _set_invalid_parameter_handler(InvalidParameterHandler);
  std::signal(SIGABRT, AbortSignalHandler);

  RecordCrashBreadcrumb("InstallCrashReporter");
}

void RecordCrashBreadcrumb(const char* event) {
  if (!event || event[0] == '\0') return;
  uint32_t seq = g_breadcrumb_seq.fetch_add(1, std::memory_order_relaxed) + 1;
  if (seq == 0) {
    seq = g_breadcrumb_seq.fetch_add(1, std::memory_order_relaxed) + 1;
  }
  BreadcrumbSlot& slot = g_breadcrumbs[(seq - 1) % kBreadcrumbCount];
  slot.seq.store(0, std::memory_order_release);
  slot.tick_ms = ::GetTickCount64();
  slot.tid = ::GetCurrentThreadId();
  CopyAsciiBounded(slot.text, kBreadcrumbTextCap, event);
  slot.seq.store(seq, std::memory_order_release);
}

std::string GetCrashLogsDirectoryUtf8() {
  if (g_logs_dir_utf8[0] == '\0') {
    ResolveAndCreateLogsDirectory();
  }
  return std::string(g_logs_dir_utf8);
}
