// Gene - Dec, 26, 2026: native GTK3 floating pin windows for Linux
#include "linux_pin_window.h"

#include <algorithm>
#include <cmath>
#include <vector>

#include <gdk/gdkkeysyms.h>

struct LinuxPinWindow {
  std::string id;
  LinuxPinWindowManager* manager = nullptr;
  GtkWidget* window = nullptr;
  GtkWidget* drawing_area = nullptr;
  GdkPixbuf* pixbuf = nullptr;
  int base_width = 0;
  int base_height = 0;
  double scale = 1.0;
  bool hovered = false;
};

namespace {

constexpr int kInitialMaxWidth = 640;
constexpr int kMinWindowSize = 48;
constexpr double kMinScale = 0.25;
constexpr double kMaxScale = 3.0;
constexpr double kZoomStep = 1.1;
constexpr double kClosePillSize = 24.0;
constexpr double kClosePillMargin = 6.0;

void GetClosePillCenter(int width, double* out_cx, double* out_cy) {
  const double radius = kClosePillSize * 0.5;
  *out_cx = static_cast<double>(width) - kClosePillMargin - radius;
  *out_cy = kClosePillMargin + radius;
}

bool IsInClosePill(int width, double x, double y) {
  double cx = 0.0;
  double cy = 0.0;
  GetClosePillCenter(width, &cx, &cy);
  const double radius = kClosePillSize * 0.5;
  const double dx = x - cx;
  const double dy = y - cy;
  return (dx * dx + dy * dy) <= (radius * radius);
}

void ApplyPinSize(LinuxPinWindow* pin) {
  if (pin == nullptr || pin->window == nullptr || pin->drawing_area == nullptr) {
    return;
  }
  const int target_w = std::max(
      kMinWindowSize,
      static_cast<int>(std::lround(static_cast<double>(pin->base_width) *
                                   pin->scale)));
  const int target_h = std::max(
      kMinWindowSize,
      static_cast<int>(std::lround(static_cast<double>(pin->base_height) *
                                   pin->scale)));
  gtk_widget_set_size_request(pin->drawing_area, target_w, target_h);
  gtk_window_resize(GTK_WINDOW(pin->window), target_w, target_h);
  gtk_widget_queue_draw(pin->drawing_area);
}

gboolean OnPinDraw(GtkWidget* widget, cairo_t* cr, gpointer user_data) {
  auto* pin = static_cast<LinuxPinWindow*>(user_data);
  if (pin == nullptr || pin->pixbuf == nullptr) {
    return FALSE;
  }

  GtkAllocation alloc{};
  gtk_widget_get_allocation(widget, &alloc);
  if (alloc.width <= 0 || alloc.height <= 0) {
    return FALSE;
  }

  const int img_w = gdk_pixbuf_get_width(pin->pixbuf);
  const int img_h = gdk_pixbuf_get_height(pin->pixbuf);
  if (img_w <= 0 || img_h <= 0) {
    return FALSE;
  }

  const double sx = static_cast<double>(alloc.width) / static_cast<double>(img_w);
  const double sy =
      static_cast<double>(alloc.height) / static_cast<double>(img_h);

  cairo_save(cr);
  cairo_scale(cr, sx, sy);
  gdk_cairo_set_source_pixbuf(cr, pin->pixbuf, 0.0, 0.0);
  cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BILINEAR);
  cairo_paint(cr);
  cairo_restore(cr);

  // 1px monochrome frame around the pinned screenshot.
  cairo_save(cr);
  cairo_set_source_rgba(cr, 0.15, 0.15, 0.15, 0.85);
  cairo_set_line_width(cr, 1.0);
  cairo_rectangle(cr, 0.5, 0.5, static_cast<double>(alloc.width) - 1.0,
                  static_cast<double>(alloc.height) - 1.0);
  cairo_stroke(cr);
  cairo_restore(cr);

  if (pin->hovered) {
    double cx = 0.0;
    double cy = 0.0;
    GetClosePillCenter(alloc.width, &cx, &cy);
    const double radius = kClosePillSize * 0.5;

    cairo_save(cr);
    cairo_set_source_rgba(cr, 0.0, 0.0, 0.0, 0.72);
    cairo_arc(cr, cx, cy, radius, 0.0, 2.0 * G_PI);
    cairo_fill(cr);

    cairo_set_source_rgba(cr, 1.0, 1.0, 1.0, 0.35);
    cairo_set_line_width(cr, 1.0);
    cairo_arc(cr, cx, cy, radius - 0.5, 0.0, 2.0 * G_PI);
    cairo_stroke(cr);

    const double arm = 4.5;
    cairo_set_source_rgba(cr, 1.0, 1.0, 1.0, 0.95);
    cairo_set_line_width(cr, 1.75);
    cairo_set_line_cap(cr, CAIRO_LINE_CAP_ROUND);
    cairo_move_to(cr, cx - arm, cy - arm);
    cairo_line_to(cr, cx + arm, cy + arm);
    cairo_move_to(cr, cx + arm, cy - arm);
    cairo_line_to(cr, cx - arm, cy + arm);
    cairo_stroke(cr);
    cairo_restore(cr);
  }

  return TRUE;
}

gboolean OnPinButtonPress(GtkWidget* widget,
                          GdkEventButton* event,
                          gpointer user_data) {
  auto* pin = static_cast<LinuxPinWindow*>(user_data);
  if (pin == nullptr || pin->window == nullptr || event == nullptr) {
    return FALSE;
  }

  if (event->button == 3) {
    gtk_widget_destroy(pin->window);
    return TRUE;
  }

  if (event->button == 1) {
    GtkAllocation alloc{};
    gtk_widget_get_allocation(widget, &alloc);
    if (IsInClosePill(alloc.width, event->x, event->y)) {
      gtk_widget_destroy(pin->window);
      return TRUE;
    }
    gtk_window_begin_move_drag(GTK_WINDOW(pin->window),
                               static_cast<gint>(event->button),
                               static_cast<gint>(event->x_root),
                               static_cast<gint>(event->y_root),
                               event->time);
    return TRUE;
  }

  return FALSE;
}

gboolean OnPinButtonRelease(GtkWidget* widget,
                            GdkEventButton* event,
                            gpointer user_data) {
  (void)widget;
  (void)event;
  (void)user_data;
  return FALSE;
}

gboolean OnPinMotionNotify(GtkWidget* widget,
                           GdkEventMotion* event,
                           gpointer user_data) {
  (void)event;
  auto* pin = static_cast<LinuxPinWindow*>(user_data);
  if (pin != nullptr && !pin->hovered) {
    pin->hovered = true;
    gtk_widget_queue_draw(widget);
  }
  return FALSE;
}

gboolean OnPinEnterNotify(GtkWidget* widget,
                          GdkEventCrossing* event,
                          gpointer user_data) {
  (void)event;
  auto* pin = static_cast<LinuxPinWindow*>(user_data);
  if (pin != nullptr && !pin->hovered) {
    pin->hovered = true;
    gtk_widget_queue_draw(widget);
  }
  return FALSE;
}

gboolean OnPinLeaveNotify(GtkWidget* widget,
                          GdkEventCrossing* event,
                          gpointer user_data) {
  auto* pin = static_cast<LinuxPinWindow*>(user_data);
  if (pin != nullptr && event != nullptr &&
      event->detail != GDK_NOTIFY_INFERIOR && pin->hovered) {
    pin->hovered = false;
    gtk_widget_queue_draw(widget);
  }
  return FALSE;
}

gboolean OnPinScroll(GtkWidget* widget,
                     GdkEventScroll* event,
                     gpointer user_data) {
  (void)widget;
  auto* pin = static_cast<LinuxPinWindow*>(user_data);
  if (pin == nullptr || event == nullptr) {
    return FALSE;
  }

  double factor = 1.0;
  if (event->direction == GDK_SCROLL_UP) {
    factor = kZoomStep;
  } else if (event->direction == GDK_SCROLL_DOWN) {
    factor = 1.0 / kZoomStep;
  } else if (event->direction == GDK_SCROLL_SMOOTH) {
    if (event->delta_y < 0.0) {
      factor = kZoomStep;
    } else if (event->delta_y > 0.0) {
      factor = 1.0 / kZoomStep;
    } else {
      return FALSE;
    }
  } else {
    return FALSE;
  }

  const double next_scale =
      std::clamp(pin->scale * factor, kMinScale, kMaxScale);
  if (std::abs(next_scale - pin->scale) > 1e-4) {
    pin->scale = next_scale;
    ApplyPinSize(pin);
  }
  return TRUE;
}

gboolean OnPinKeyPress(GtkWidget* widget,
                       GdkEventKey* event,
                       gpointer user_data) {
  (void)widget;
  auto* pin = static_cast<LinuxPinWindow*>(user_data);
  if (pin != nullptr && pin->window != nullptr && event != nullptr &&
      event->keyval == GDK_KEY_Escape) {
    gtk_widget_destroy(pin->window);
    return TRUE;
  }
  return FALSE;
}

}  // namespace

void LinuxPinWindowManager::OnPinDestroy(GtkWidget* widget, gpointer user_data) {
  (void)widget;
  auto* pin = static_cast<LinuxPinWindow*>(user_data);
  if (pin == nullptr) {
    return;
  }
  if (pin->manager != nullptr) {
    auto it = pin->manager->pins_.find(pin->id);
    if (it != pin->manager->pins_.end() && it->second == pin) {
      pin->manager->pins_.erase(it);
    }
  }
  if (pin->pixbuf != nullptr) {
    g_object_unref(pin->pixbuf);
    pin->pixbuf = nullptr;
  }
  pin->window = nullptr;
  pin->drawing_area = nullptr;
  delete pin;
}

LinuxPinWindowManager::~LinuxPinWindowManager() {
  CloseAll();
}

std::string LinuxPinWindowManager::CreatePin(const uint8_t* png_bytes,
                                             size_t png_len,
                                             const std::string& title) {
  if (png_bytes == nullptr || png_len == 0) {
    return {};
  }

  GdkPixbufLoader* loader = gdk_pixbuf_loader_new();
  if (loader == nullptr) {
    return {};
  }

  GError* error = nullptr;
  if (!gdk_pixbuf_loader_write(loader,
                               reinterpret_cast<const guchar*>(png_bytes),
                               static_cast<gsize>(png_len), &error)) {
    g_clear_error(&error);
    g_object_unref(loader);
    return {};
  }
  if (!gdk_pixbuf_loader_close(loader, &error)) {
    g_clear_error(&error);
    g_object_unref(loader);
    return {};
  }

  GdkPixbuf* raw_pixbuf = gdk_pixbuf_loader_get_pixbuf(loader);
  if (raw_pixbuf == nullptr) {
    g_object_unref(loader);
    return {};
  }

  GdkPixbuf* pixbuf = GDK_PIXBUF(g_object_ref(raw_pixbuf));
  g_object_unref(loader);

  const int img_w = gdk_pixbuf_get_width(pixbuf);
  const int img_h = gdk_pixbuf_get_height(pixbuf);
  if (img_w <= 0 || img_h <= 0) {
    g_object_unref(pixbuf);
    return {};
  }

  const double initial_scale =
      (img_w > kInitialMaxWidth)
          ? (static_cast<double>(kInitialMaxWidth) / static_cast<double>(img_w))
          : 1.0;
  const int init_w = std::max(
      kMinWindowSize,
      static_cast<int>(std::lround(static_cast<double>(img_w) * initial_scale)));
  const int init_h = std::max(
      kMinWindowSize,
      static_cast<int>(std::lround(static_cast<double>(img_h) * initial_scale)));

  auto* pin = new LinuxPinWindow();
  pin->id = "pin_" + std::to_string(next_id_++);
  pin->manager = this;
  pin->pixbuf = pixbuf;
  pin->base_width = init_w;
  pin->base_height = init_h;
  pin->scale = 1.0;

  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
  gtk_window_set_keep_above(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_taskbar_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_resizable(GTK_WINDOW(window), FALSE);
  gtk_window_set_default_size(GTK_WINDOW(window), init_w, init_h);
  gtk_window_set_title(GTK_WINDOW(window),
                       title.empty() ? "SnipSnap Pin" : title.c_str());

  GtkWidget* drawing_area = gtk_drawing_area_new();
  gtk_widget_set_size_request(drawing_area, init_w, init_h);
  gtk_widget_set_can_focus(drawing_area, TRUE);
  gtk_widget_add_events(
      drawing_area,
      GDK_BUTTON_PRESS_MASK | GDK_BUTTON_RELEASE_MASK |
          GDK_POINTER_MOTION_MASK | GDK_ENTER_NOTIFY_MASK |
          GDK_LEAVE_NOTIFY_MASK | GDK_SCROLL_MASK | GDK_SMOOTH_SCROLL_MASK |
          GDK_KEY_PRESS_MASK);
  gtk_widget_add_events(window, GDK_KEY_PRESS_MASK);

  gtk_container_add(GTK_CONTAINER(window), drawing_area);

  pin->window = window;
  pin->drawing_area = drawing_area;
  pins_[pin->id] = pin;

  g_signal_connect(drawing_area, "draw", G_CALLBACK(OnPinDraw), pin);
  g_signal_connect(drawing_area, "button-press-event",
                   G_CALLBACK(OnPinButtonPress), pin);
  g_signal_connect(drawing_area, "button-release-event",
                   G_CALLBACK(OnPinButtonRelease), pin);
  g_signal_connect(drawing_area, "motion-notify-event",
                   G_CALLBACK(OnPinMotionNotify), pin);
  g_signal_connect(drawing_area, "enter-notify-event",
                   G_CALLBACK(OnPinEnterNotify), pin);
  g_signal_connect(drawing_area, "leave-notify-event",
                   G_CALLBACK(OnPinLeaveNotify), pin);
  g_signal_connect(drawing_area, "scroll-event", G_CALLBACK(OnPinScroll), pin);
  g_signal_connect(window, "key-press-event", G_CALLBACK(OnPinKeyPress), pin);
  g_signal_connect(window, "destroy",
                   G_CALLBACK(LinuxPinWindowManager::OnPinDestroy), pin);

  gtk_widget_show_all(window);
  return pin->id;
}

int LinuxPinWindowManager::CloseAll() {
  if (pins_.empty()) {
    return 0;
  }

  // Copy widget pointers locally because gtk_widget_destroy fires "destroy",
  // which erases entries from pins_.
  std::vector<GtkWidget*> windows;
  windows.reserve(pins_.size());
  for (const auto& entry : pins_) {
    if (entry.second != nullptr && entry.second->window != nullptr) {
      windows.push_back(entry.second->window);
    }
  }

  const int count = static_cast<int>(windows.size());
  for (GtkWidget* window : windows) {
    if (GTK_IS_WIDGET(window)) {
      gtk_widget_destroy(window);
    }
  }
  pins_.clear();
  return count;
}
