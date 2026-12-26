#ifndef FLUTTER_LINUX_QUICK_ACCESS_OVERLAY_H_
#define FLUTTER_LINUX_QUICK_ACCESS_OVERLAY_H_

#include <functional>
#include <string>
#include <vector>

#include <gtk/gtk.h>

struct QuickAccessCard;

// Manages non-activating GTK3 quick-access capture overlay cards stacked
// at the bottom-right corner of the primary monitor workarea.
class LinuxQuickAccessManager {
 public:
  using ActionCallback =
      std::function<void(const std::string& id, const std::string& action)>;

  explicit LinuxQuickAccessManager(ActionCallback on_action);
  ~LinuxQuickAccessManager();

  LinuxQuickAccessManager(const LinuxQuickAccessManager&) = delete;
  LinuxQuickAccessManager& operator=(const LinuxQuickAccessManager&) = delete;

  // Shows or replaces a quick-access card. Returns true if the image loaded
  // and the card was presented.
  bool ShowCard(const std::string& id,
                const std::string& image_path,
                const std::string& title,
                const std::string& subtitle,
                int auto_dismiss_ms,
                bool dark_mode,
                int max_visible_cards = 3);

  // Dismisses a single card by ID. Fires "dismissed" only if notify_dart is true.
  void DismissCard(const std::string& id, bool notify_dart = false);

  // Dismisses all active cards. Fires "dismissed" only if notify_dart is true.
  void DismissAll(bool notify_dart = false);

  // Displays a short status toast message inside an existing card.
  void ShowToast(const std::string& id, const std::string& message);

  // Updates light/dark theme styling across all active cards.
  void SetDarkMode(bool dark_mode);

 private:
  void EnsureCssProvider();
  void ApplyThemeToCard(QuickAccessCard* card);
  void RepositionAll();
  QuickAccessCard* FindCard(const std::string& id) const;

  static void OnCardDestroy(GtkWidget* widget, gpointer user_data);
  static gboolean OnAutoDismissTimer(gpointer user_data);
  static gboolean OnToastTimer(gpointer user_data);
  static gboolean OnEnterNotify(GtkWidget* widget,
                                GdkEventCrossing* event,
                                gpointer user_data);
  static gboolean OnLeaveNotify(GtkWidget* widget,
                                GdkEventCrossing* event,
                                gpointer user_data);
  static void OnActionClicked(GtkButton* button, gpointer user_data);
  static void OnDragDataGet(GtkWidget* widget,
                            GdkDragContext* context,
                            GtkSelectionData* selection_data,
                            guint info,
                            guint time_,
                            gpointer user_data);

  ActionCallback on_action_;
  std::vector<QuickAccessCard*> cards_;
  GtkCssProvider* css_provider_ = nullptr;
  bool dark_mode_ = false;
  bool destroying_ = false;
  bool suppress_reposition_ = false;
};

#endif  // FLUTTER_LINUX_QUICK_ACCESS_OVERLAY_H_
