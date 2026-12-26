#ifndef FLUTTER_LINUX_CAPTURE_PLUGIN_H_
#define FLUTTER_LINUX_CAPTURE_PLUGIN_H_

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

// Registers the snipsnap/capture method channel and main-window handlers.
void LinuxCapturePluginRegister(FlView* view, GtkWindow* main_window);

// Disconnects window signals, closes pin windows, and tears down the channel.
void LinuxCapturePluginDispose();

#endif  // FLUTTER_LINUX_CAPTURE_PLUGIN_H_
