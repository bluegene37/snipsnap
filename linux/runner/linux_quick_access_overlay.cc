// Gene - Dec, 26, 2026: native GTK3 quick-access capture overlay cards for Linux
#include "linux_quick_access_overlay.h"

#include <algorithm>
#include <cstdlib>
#include <utility>
#include <vector>

#include <cairo.h>
#include <gdk-pixbuf/gdk-pixbuf.h>
#include <gtk/gtk.h>

struct QuickAccessCard {
  std::string id;
  std::string image_path;
  std::string subtitle;
  int auto_dismiss_ms = 8000;
  bool silent_dismiss = false;
  guint dismiss_timer_id = 0;
  guint toast_timer_id = 0;
  LinuxQuickAccessManager* manager = nullptr;
  GtkWidget* window = nullptr;
  GtkWidget* card_box = nullptr;
  GtkWidget* subtitle_label = nullptr;
  GtkWidget* toast_label = nullptr;
};

namespace {

constexpr int kCardWidth = 312;
constexpr int kCardHeight = 124;
constexpr int kThumbSize = 88;
constexpr int kScreenMargin = 16;
constexpr int kCardSpacing = 12;
constexpr guint kToastDurationMs = 1800;

const char* kQuickAccessCss = R"CSS(
.snipsnap-qa-win {
  border-radius: 10px;
  border-width: 1px;
  border-style: solid;
}
.snipsnap-qa-win.dark {
  background-color: #18181b;
  color: #f4f4f5;
  border-color: #3f3f46;
}
.snipsnap-qa-win.light {
  background-color: #ffffff;
  color: #18181b;
  border-color: #d4d4d8;
}
.snipsnap-qa-title {
  font-size: 12px;
  font-weight: 600;
}
.snipsnap-qa-sub {
  font-size: 11px;
  opacity: 0.72;
}
.snipsnap-qa-toast {
  font-size: 11px;
  font-weight: 600;
  color: #22c55e;
}
.snipsnap-qa-win.light .snipsnap-qa-toast {
  color: #16a34a;
}
.snipsnap-qa-btn {
  padding: 2px 6px;
  min-height: 22px;
  min-width: 0;
  font-size: 11px;
  border-radius: 4px;
  background-image: none;
  box-shadow: none;
}
.snipsnap-qa-win.dark .snipsnap-qa-btn {
  background-color: #27272a;
  color: #f4f4f5;
  border: 1px solid #3f3f46;
}
.snipsnap-qa-win.dark .snipsnap-qa-btn:hover {
  background-color: #3f3f46;
}
.snipsnap-qa-win.light .snipsnap-qa-btn {
  background-color: #f4f4f5;
  color: #18181b;
  border: 1px solid #d4d4d8;
}
.snipsnap-qa-win.light .snipsnap-qa-btn:hover {
  background-color: #e4e4e7;
}
.snipsnap-qa-close {
  padding: 0 4px;
  min-height: 20px;
  min-width: 20px;
  font-size: 12px;
  border-radius: 4px;
  background-image: none;
  box-shadow: none;
  border: none;
  background-color: transparent;
}
.snipsnap-qa-win.dark .snipsnap-qa-close {
  color: #a1a1aa;
}
.snipsnap-qa-win.dark .snipsnap-qa-close:hover {
  background-color: #27272a;
  color: #ffffff;
}
.snipsnap-qa-win.light .snipsnap-qa-close {
  color: #71717a;
}
.snipsnap-qa-win.light .snipsnap-qa-close:hover {
  background-color: #e4e4e7;
  color: #18181b;
}
)CSS";

void CancelTimer(guint& timer_id) {
  if (timer_id != 0) {
    g_source_remove(timer_id);
    timer_id = 0;
  }
}

void StartDismissTimer(QuickAccessCard* card,
                       GSourceFunc callback) {
  if (card == nullptr || card->auto_dismiss_ms <= 0) {
    return;
  }
  CancelTimer(card->dismiss_timer_id);
  card->dismiss_timer_id = g_timeout_add(
      static_cast<guint>(card->auto_dismiss_ms), callback, card);
}

GtkWidget* CreateActionButton(const char* label,
                              const char* style_class,
                              const char* action_name,
                              QuickAccessCard* card,
                              GCallback callback) {
  GtkWidget* btn = gtk_button_new_with_label(label);
  gtk_widget_set_can_focus(btn, FALSE);
  gtk_style_context_add_class(gtk_widget_get_style_context(btn), style_class);
  g_object_set_data(G_OBJECT(btn), "qa-card", card);
  g_object_set_data(
      G_OBJECT(btn), "qa-action",
      const_cast<gpointer>(static_cast<const void*>(action_name)));
  g_signal_connect(btn, "clicked", callback, nullptr);
  return btn;
}

}  // namespace

LinuxQuickAccessManager::LinuxQuickAccessManager(ActionCallback on_action)
    : on_action_(std::move(on_action)) {}

LinuxQuickAccessManager::~LinuxQuickAccessManager() {
  destroying_ = true;
  DismissAll(false);
  if (css_provider_ != nullptr) {
    GdkScreen* screen = gdk_screen_get_default();
    if (screen != nullptr) {
      gtk_style_context_remove_provider_for_screen(
          screen, GTK_STYLE_PROVIDER(css_provider_));
    }
    g_clear_object(&css_provider_);
  }
}

void LinuxQuickAccessManager::EnsureCssProvider() {
  if (css_provider_ != nullptr) {
    return;
  }
  css_provider_ = gtk_css_provider_new();
  if (css_provider_ == nullptr) {
    return;
  }
  gtk_css_provider_load_from_data(css_provider_, kQuickAccessCss, -1, nullptr);
  GdkScreen* screen = gdk_screen_get_default();
  if (screen != nullptr) {
    gtk_style_context_add_provider_for_screen(
        screen, GTK_STYLE_PROVIDER(css_provider_),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  }
}

void LinuxQuickAccessManager::ApplyThemeToCard(QuickAccessCard* card) {
  if (card == nullptr || card->window == nullptr) {
    return;
  }
  GtkStyleContext* ctx = gtk_widget_get_style_context(card->window);
  gtk_style_context_remove_class(ctx, dark_mode_ ? "light" : "dark");
  gtk_style_context_add_class(ctx, dark_mode_ ? "dark" : "light");
  gtk_widget_queue_draw(card->window);
}

QuickAccessCard* LinuxQuickAccessManager::FindCard(const std::string& id) const {
  for (QuickAccessCard* card : cards_) {
    if (card != nullptr && card->id == id) {
      return card;
    }
  }
  return nullptr;
}

void LinuxQuickAccessManager::RepositionAll() {
  if (suppress_reposition_ || cards_.empty()) {
    return;
  }

  GdkRectangle workarea{0, 0, 1280, 720};
  GdkDisplay* display = gdk_display_get_default();
  if (display != nullptr) {
    GdkMonitor* monitor = gdk_display_get_primary_monitor(display);
    if (monitor == nullptr && gdk_display_get_n_monitors(display) > 0) {
      monitor = gdk_display_get_monitor(display, 0);
    }
    if (monitor != nullptr) {
      gdk_monitor_get_workarea(monitor, &workarea);
    }
  }

  const int count = static_cast<int>(cards_.size());
  for (int i = 0; i < count; ++i) {
    QuickAccessCard* card = cards_[static_cast<size_t>(i)];
    if (card == nullptr || card->window == nullptr) {
      continue;
    }
    // Newest card sits at the bottom-right, older cards stack upward.
    const int from_bottom = count - 1 - i;
    const int x = std::max(
        workarea.x, workarea.x + workarea.width - kCardWidth - kScreenMargin);
    const int y = std::max(
        workarea.y,
        workarea.y + workarea.height - kScreenMargin -
            (from_bottom + 1) * kCardHeight - from_bottom * kCardSpacing);
    gtk_window_move(GTK_WINDOW(card->window), x, y);
  }
}

void LinuxQuickAccessManager::OnCardDestroy(GtkWidget* widget,
                                            gpointer user_data) {
  (void)widget;
  auto* card = static_cast<QuickAccessCard*>(user_data);
  if (card == nullptr) {
    return;
  }

  CancelTimer(card->dismiss_timer_id);
  CancelTimer(card->toast_timer_id);

  LinuxQuickAccessManager* mgr = card->manager;
  const std::string card_id = card->id;
  const bool notify = !card->silent_dismiss;

  if (mgr != nullptr) {
    auto it = std::find(mgr->cards_.begin(), mgr->cards_.end(), card);
    if (it != mgr->cards_.end()) {
      mgr->cards_.erase(it);
    }
  }

  card->window = nullptr;
  card->card_box = nullptr;
  card->subtitle_label = nullptr;
  card->toast_label = nullptr;
  delete card;

  if (mgr != nullptr && !mgr->destroying_) {
    mgr->RepositionAll();
    if (notify && mgr->on_action_) {
      mgr->on_action_(card_id, "dismissed");
    }
  }
}

gboolean LinuxQuickAccessManager::OnAutoDismissTimer(gpointer user_data) {
  auto* card = static_cast<QuickAccessCard*>(user_data);
  if (card == nullptr) {
    return G_SOURCE_REMOVE;
  }
  card->dismiss_timer_id = 0;
  card->silent_dismiss = false;
  if (card->window != nullptr && GTK_IS_WIDGET(card->window)) {
    gtk_widget_destroy(card->window);
  }
  return G_SOURCE_REMOVE;
}

gboolean LinuxQuickAccessManager::OnToastTimer(gpointer user_data) {
  auto* card = static_cast<QuickAccessCard*>(user_data);
  if (card == nullptr) {
    return G_SOURCE_REMOVE;
  }
  card->toast_timer_id = 0;
  if (card->toast_label != nullptr && GTK_IS_WIDGET(card->toast_label)) {
    gtk_widget_hide(card->toast_label);
  }
  if (card->subtitle_label != nullptr && GTK_IS_WIDGET(card->subtitle_label) &&
      !card->subtitle.empty()) {
    gtk_widget_show(card->subtitle_label);
  }
  return G_SOURCE_REMOVE;
}

gboolean LinuxQuickAccessManager::OnEnterNotify(GtkWidget* widget,
                                                GdkEventCrossing* event,
                                                gpointer user_data) {
  (void)widget;
  (void)event;
  auto* card = static_cast<QuickAccessCard*>(user_data);
  if (card != nullptr) {
    CancelTimer(card->dismiss_timer_id);
  }
  return FALSE;
}

gboolean LinuxQuickAccessManager::OnLeaveNotify(GtkWidget* widget,
                                                GdkEventCrossing* event,
                                                gpointer user_data) {
  (void)widget;
  auto* card = static_cast<QuickAccessCard*>(user_data);
  if (card != nullptr && event != nullptr &&
      event->detail != GDK_NOTIFY_INFERIOR) {
    StartDismissTimer(card, &LinuxQuickAccessManager::OnAutoDismissTimer);
  }
  return FALSE;
}

void LinuxQuickAccessManager::OnActionClicked(GtkButton* button,
                                              gpointer user_data) {
  (void)user_data;
  if (button == nullptr) {
    return;
  }
  auto* card = static_cast<QuickAccessCard*>(
      g_object_get_data(G_OBJECT(button), "qa-card"));
  const auto* action = static_cast<const char*>(
      g_object_get_data(G_OBJECT(button), "qa-action"));
  if (card == nullptr || action == nullptr) {
    return;
  }
  if (std::string(action) == "dismissed") {
    card->silent_dismiss = false;
    if (card->window != nullptr && GTK_IS_WIDGET(card->window)) {
      gtk_widget_destroy(card->window);
    }
    return;
  }
  if (card->manager != nullptr && card->manager->on_action_) {
    card->manager->on_action_(card->id, action);
  }
}

void LinuxQuickAccessManager::OnDragDataGet(GtkWidget* widget,
                                            GdkDragContext* context,
                                            GtkSelectionData* selection_data,
                                            guint info,
                                            guint time_,
                                            gpointer user_data) {
  (void)widget;
  (void)context;
  (void)info;
  (void)time_;
  auto* card = static_cast<QuickAccessCard*>(user_data);
  if (card == nullptr || card->image_path.empty() ||
      selection_data == nullptr) {
    return;
  }

  gchar* uri = nullptr;
  if (g_path_is_absolute(card->image_path.c_str())) {
    uri = g_filename_to_uri(card->image_path.c_str(), nullptr, nullptr);
  } else {
    gchar* abs_path = realpath(card->image_path.c_str(), nullptr);
    if (abs_path != nullptr) {
      uri = g_filename_to_uri(abs_path, nullptr, nullptr);
      free(abs_path);
    }
  }
  if (uri != nullptr) {
    gchar* uris[2] = {uri, nullptr};
    gtk_selection_data_set_uris(selection_data, uris);
    g_free(uri);
  }
}

bool LinuxQuickAccessManager::ShowCard(const std::string& id,
                                       const std::string& image_path,
                                       const std::string& title,
                                       const std::string& subtitle,
                                       int auto_dismiss_ms,
                                       bool dark_mode,
                                       int max_visible_cards) {
  if (id.empty() || image_path.empty()) {
    return false;
  }

  GError* error = nullptr;
  GdkPixbuf* pixbuf = gdk_pixbuf_new_from_file_at_scale(
      image_path.c_str(), kThumbSize, kThumbSize, TRUE, &error);
  if (pixbuf == nullptr) {
    g_clear_error(&error);
    return false;
  }

  dark_mode_ = dark_mode;
  EnsureCssProvider();

  if (FindCard(id) != nullptr) {
    DismissCard(id, false);
  }

  const size_t cap = static_cast<size_t>(std::max(1, max_visible_cards));
  while (cards_.size() >= cap) {
    const std::string oldest_id = cards_.front()->id;
    DismissCard(oldest_id, true);
  }

  auto* card = new QuickAccessCard();
  card->id = id;
  card->image_path = image_path;
  card->subtitle = subtitle;
  card->auto_dismiss_ms = auto_dismiss_ms;
  card->manager = this;

  GtkWidget* window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
  gtk_window_set_decorated(GTK_WINDOW(window), FALSE);
  gtk_window_set_accept_focus(GTK_WINDOW(window), FALSE);
  gtk_window_set_focus_on_map(GTK_WINDOW(window), FALSE);
  gtk_window_set_keep_above(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_taskbar_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_skip_pager_hint(GTK_WINDOW(window), TRUE);
  gtk_window_set_resizable(GTK_WINDOW(window), FALSE);
  gtk_window_set_type_hint(GTK_WINDOW(window),
                           GDK_WINDOW_TYPE_HINT_NOTIFICATION);
  gtk_widget_set_size_request(window, kCardWidth, kCardHeight);
  gtk_window_set_default_size(GTK_WINDOW(window), kCardWidth, kCardHeight);
  gtk_style_context_add_class(gtk_widget_get_style_context(window),
                              "snipsnap-qa-win");

  GtkWidget* card_box = gtk_event_box_new();
  gtk_event_box_set_visible_window(GTK_EVENT_BOX(card_box), FALSE);
  gtk_widget_add_events(card_box,
                        GDK_ENTER_NOTIFY_MASK | GDK_LEAVE_NOTIFY_MASK);
  gtk_container_add(GTK_CONTAINER(window), card_box);

  GtkWidget* root_row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 10);
  gtk_container_set_border_width(GTK_CONTAINER(root_row), 10);
  gtk_container_add(GTK_CONTAINER(card_box), root_row);

  GtkWidget* thumb_box = gtk_event_box_new();
  gtk_event_box_set_visible_window(GTK_EVENT_BOX(thumb_box), FALSE);
  gtk_widget_set_size_request(thumb_box, kThumbSize, kThumbSize);
  gtk_widget_set_valign(thumb_box, GTK_ALIGN_CENTER);

  GtkWidget* image = gtk_image_new_from_pixbuf(pixbuf);
  gtk_container_add(GTK_CONTAINER(thumb_box), image);
  gtk_box_pack_start(GTK_BOX(root_row), thumb_box, FALSE, FALSE, 0);

  const GtkTargetEntry targets[] = {
      {const_cast<gchar*>("text/uri-list"), 0, 0}};
  gtk_drag_source_set(thumb_box, GDK_BUTTON1_MASK, targets, 1, GDK_ACTION_COPY);
  gtk_drag_source_set_icon_pixbuf(thumb_box, pixbuf);
  g_signal_connect(thumb_box, "drag-data-get",
                   G_CALLBACK(LinuxQuickAccessManager::OnDragDataGet), card);
  g_object_unref(pixbuf);

  GtkWidget* right_col = gtk_box_new(GTK_ORIENTATION_VERTICAL, 4);
  gtk_widget_set_hexpand(right_col, TRUE);
  gtk_box_pack_start(GTK_BOX(root_row), right_col, TRUE, TRUE, 0);

  GtkWidget* header_row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4);
  gtk_box_pack_start(GTK_BOX(right_col), header_row, FALSE, FALSE, 0);

  GtkWidget* title_label = gtk_label_new(
      title.empty() ? "SnipSnap Capture" : title.c_str());
  gtk_label_set_xalign(GTK_LABEL(title_label), 0.0f);
  gtk_label_set_ellipsize(GTK_LABEL(title_label), PANGO_ELLIPSIZE_END);
  gtk_widget_set_hexpand(title_label, TRUE);
  gtk_style_context_add_class(gtk_widget_get_style_context(title_label),
                              "snipsnap-qa-title");
  gtk_box_pack_start(GTK_BOX(header_row), title_label, TRUE, TRUE, 0);

  GtkWidget* close_btn = CreateActionButton(
      "\xC3\x97", "snipsnap-qa-close", "dismissed", card,
      G_CALLBACK(LinuxQuickAccessManager::OnActionClicked));
  gtk_box_pack_end(GTK_BOX(header_row), close_btn, FALSE, FALSE, 0);

  GtkWidget* subtitle_label = gtk_label_new(subtitle.c_str());
  gtk_label_set_xalign(GTK_LABEL(subtitle_label), 0.0f);
  gtk_label_set_ellipsize(GTK_LABEL(subtitle_label), PANGO_ELLIPSIZE_END);
  gtk_style_context_add_class(gtk_widget_get_style_context(subtitle_label),
                              "snipsnap-qa-sub");
  gtk_box_pack_start(GTK_BOX(right_col), subtitle_label, FALSE, FALSE, 0);

  GtkWidget* toast_label = gtk_label_new("");
  gtk_label_set_xalign(GTK_LABEL(toast_label), 0.0f);
  gtk_label_set_ellipsize(GTK_LABEL(toast_label), PANGO_ELLIPSIZE_END);
  gtk_style_context_add_class(gtk_widget_get_style_context(toast_label),
                              "snipsnap-qa-toast");
  gtk_box_pack_start(GTK_BOX(right_col), toast_label, FALSE, FALSE, 0);

  GtkWidget* actions_row = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 4);
  gtk_widget_set_valign(actions_row, GTK_ALIGN_END);
  gtk_box_pack_end(GTK_BOX(right_col), actions_row, FALSE, FALSE, 0);

  gtk_box_pack_start(
      GTK_BOX(actions_row),
      CreateActionButton("Copy", "snipsnap-qa-btn", "copy", card,
                         G_CALLBACK(LinuxQuickAccessManager::OnActionClicked)),
      TRUE, TRUE, 0);
  gtk_box_pack_start(
      GTK_BOX(actions_row),
      CreateActionButton("Save", "snipsnap-qa-btn", "save", card,
                         G_CALLBACK(LinuxQuickAccessManager::OnActionClicked)),
      TRUE, TRUE, 0);
  gtk_box_pack_start(
      GTK_BOX(actions_row),
      CreateActionButton("Pin", "snipsnap-qa-btn", "pin", card,
                         G_CALLBACK(LinuxQuickAccessManager::OnActionClicked)),
      TRUE, TRUE, 0);
  gtk_box_pack_start(
      GTK_BOX(actions_row),
      CreateActionButton("Edit", "snipsnap-qa-btn", "edit", card,
                         G_CALLBACK(LinuxQuickAccessManager::OnActionClicked)),
      TRUE, TRUE, 0);

  card->window = window;
  card->card_box = card_box;
  card->subtitle_label = subtitle_label;
  card->toast_label = toast_label;
  cards_.push_back(card);

  ApplyThemeToCard(card);

  g_signal_connect(card_box, "enter-notify-event",
                   G_CALLBACK(LinuxQuickAccessManager::OnEnterNotify), card);
  g_signal_connect(card_box, "leave-notify-event",
                   G_CALLBACK(LinuxQuickAccessManager::OnLeaveNotify), card);
  g_signal_connect(window, "destroy",
                   G_CALLBACK(LinuxQuickAccessManager::OnCardDestroy), card);

  RepositionAll();
  gtk_widget_show_all(window);
  gtk_widget_hide(toast_label);
  if (subtitle.empty()) {
    gtk_widget_hide(subtitle_label);
  }

  StartDismissTimer(card, &LinuxQuickAccessManager::OnAutoDismissTimer);
  return true;
}

void LinuxQuickAccessManager::DismissCard(const std::string& id,
                                          bool notify_dart) {
  QuickAccessCard* card = FindCard(id);
  if (card == nullptr) {
    return;
  }
  card->silent_dismiss = !notify_dart;
  if (card->window != nullptr && GTK_IS_WIDGET(card->window)) {
    gtk_widget_destroy(card->window);
  }
}

void LinuxQuickAccessManager::DismissAll(bool notify_dart) {
  if (cards_.empty()) {
    return;
  }

  // Snapshot windows locally because gtk_widget_destroy triggers OnCardDestroy,
  // which mutates cards_.
  std::vector<GtkWidget*> windows;
  windows.reserve(cards_.size());
  for (QuickAccessCard* card : cards_) {
    if (card != nullptr) {
      card->silent_dismiss = !notify_dart;
      if (card->window != nullptr) {
        windows.push_back(card->window);
      }
    }
  }

  suppress_reposition_ = true;
  for (GtkWidget* window : windows) {
    if (GTK_IS_WIDGET(window)) {
      gtk_widget_destroy(window);
    }
  }
  suppress_reposition_ = false;
  cards_.clear();
}

void LinuxQuickAccessManager::ShowToast(const std::string& id,
                                        const std::string& message) {
  QuickAccessCard* card = FindCard(id);
  if (card == nullptr || card->toast_label == nullptr) {
    return;
  }
  CancelTimer(card->toast_timer_id);
  gtk_label_set_text(GTK_LABEL(card->toast_label), message.c_str());
  if (card->subtitle_label != nullptr && GTK_IS_WIDGET(card->subtitle_label)) {
    gtk_widget_hide(card->subtitle_label);
  }
  gtk_widget_show(card->toast_label);
  card->toast_timer_id = g_timeout_add(
      kToastDurationMs, &LinuxQuickAccessManager::OnToastTimer, card);
}

void LinuxQuickAccessManager::SetDarkMode(bool dark_mode) {
  dark_mode_ = dark_mode;
  for (QuickAccessCard* card : cards_) {
    ApplyThemeToCard(card);
  }
}
