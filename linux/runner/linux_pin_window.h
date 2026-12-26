#ifndef FLUTTER_LINUX_PIN_WINDOW_H_
#define FLUTTER_LINUX_PIN_WINDOW_H_

#include <cstddef>
#include <cstdint>
#include <map>
#include <string>

#include <gtk/gtk.h>

struct LinuxPinWindow;

// Manages always-on-top GTK3 floating pin windows decoded from PNG bytes.
class LinuxPinWindowManager {
 public:
  LinuxPinWindowManager() = default;
  ~LinuxPinWindowManager();

  LinuxPinWindowManager(const LinuxPinWindowManager&) = delete;
  LinuxPinWindowManager& operator=(const LinuxPinWindowManager&) = delete;

  // Decodes PNG bytes and opens a borderless floating pin window.
  // Returns the assigned pin ID (e.g. "pin_1"), or empty string on failure.
  std::string CreatePin(const uint8_t* png_bytes,
                        size_t png_len,
                        const std::string& title);

  // Destroys all active pin windows and returns how many were closed.
  int CloseAll();

 private:
  static void OnPinDestroy(GtkWidget* widget, gpointer user_data);

  uint64_t next_id_ = 1;
  std::map<std::string, LinuxPinWindow*> pins_;
};

#endif  // FLUTTER_LINUX_PIN_WINDOW_H_
