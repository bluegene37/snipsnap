// Gene - Dec, 26, 2026: native Win32 floating quick-access capture overlay manager
#ifndef RUNNER_QUICK_ACCESS_OVERLAY_H_
#define RUNNER_QUICK_ACCESS_OVERLAY_H_

#include <functional>
#include <memory>
#include <string>
#include <vector>

struct QuickAccessCardSpec {
  std::string id;
  std::wstring image_path;
  std::wstring title;
  std::wstring initial_badge;
  bool is_dark = false;
  int auto_dismiss_seconds = 8;
  int max_visible_cards = 3;
};

class QuickAccessOverlayManager {
 public:
  using ActionCallback =
      std::function<void(const std::string& id, const std::string& action)>;

  explicit QuickAccessOverlayManager(ActionCallback callback);
  ~QuickAccessOverlayManager();

  QuickAccessOverlayManager(const QuickAccessOverlayManager&) = delete;
  QuickAccessOverlayManager& operator=(const QuickAccessOverlayManager&) =
      delete;

  bool ShowCard(const QuickAccessCardSpec& spec);
  void DismissCard(const std::string& id, bool notify_dart = false);
  void DismissAll(bool notify_dart = false);
  void ShowFeedback(const std::string& id, const std::wstring& message);
  void SetTheme(bool is_dark);

 private:
  struct CardEntry;

  void RelayoutCards();
  void HandleCardAction(const std::string& id, const std::string& action);

  ActionCallback callback_;
  std::vector<std::shared_ptr<CardEntry>> cards_;
  std::shared_ptr<bool> alive_ = std::make_shared<bool>(true);
  void* anchor_monitor_ = nullptr;
  long anchor_work_left_ = 0;
  long anchor_work_top_ = 0;
  long anchor_work_right_ = 1280;
  long anchor_work_bottom_ = 720;
  unsigned int anchor_dpi_ = 96;
  bool class_registered_ = false;
  bool shutting_down_ = false;
};

#endif  // RUNNER_QUICK_ACCESS_OVERLAY_H_
