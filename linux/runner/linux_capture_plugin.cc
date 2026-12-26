// Gene - Dec, 26, 2026: native GTK3 MethodChannel plugin for snipsnap/capture
#include "linux_capture_plugin.h"

#include <cstdint>
#include <cstring>
#include <memory>
#include <string>

#include "linux_pin_window.h"
// Gene - Dec, 26, 2026: wire quick-access overlay and video player managers
#include "linux_quick_access_overlay.h"
#include "linux_video_player.h"

namespace {

struct LinuxCapturePluginState {
  FlMethodChannel* channel = nullptr;
  FlTextureRegistrar* texture_registrar = nullptr;
  GtkWindow* main_window = nullptr;
  gulong delete_handler_id = 0;
  gulong destroy_handler_id = 0;
  bool close_to_tray = false;
  bool shutting_down = false;
  std::unique_ptr<LinuxPinWindowManager> pin_manager;
  std::unique_ptr<LinuxQuickAccessManager> quick_access_manager;
  std::unique_ptr<LinuxVideoPlayerManager> video_player_manager;
};

std::unique_ptr<LinuxCapturePluginState> g_plugin;

bool LookupBoolArg(FlValue* args, const char* key, bool default_value) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return default_value;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_BOOL) {
    return fl_value_get_bool(value) != FALSE;
  }
  return default_value;
}

int64_t LookupIntArg(FlValue* args, const char* key, int64_t default_value) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return default_value;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr) {
    return default_value;
  }
  const FlValueType type = fl_value_get_type(value);
  if (type == FL_VALUE_TYPE_INT) {
    return fl_value_get_int(value);
  }
  if (type == FL_VALUE_TYPE_FLOAT) {
    return static_cast<int64_t>(fl_value_get_float(value));
  }
  return default_value;
}

double LookupDoubleArg(FlValue* args, const char* key, double default_value) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return default_value;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == nullptr) {
    return default_value;
  }
  const FlValueType type = fl_value_get_type(value);
  if (type == FL_VALUE_TYPE_FLOAT) {
    return fl_value_get_float(value);
  }
  if (type == FL_VALUE_TYPE_INT) {
    return static_cast<double>(fl_value_get_int(value));
  }
  return default_value;
}

std::string LookupStringArg(FlValue* args,
                            const char* key,
                            const std::string& default_value = "") {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return default_value;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING) {
    const gchar* raw = fl_value_get_string(value);
    if (raw != nullptr) {
      return std::string(raw);
    }
  }
  return default_value;
}

bool HasArg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return false;
  }
  return fl_value_lookup_string(args, key) != nullptr;
}

void EmitMethod(const char* method, FlValue* args) {
  if (!g_plugin || g_plugin->shutting_down || g_plugin->channel == nullptr ||
      method == nullptr) {
    return;
  }
  fl_method_channel_invoke_method(g_plugin->channel, method, args, nullptr,
                                  nullptr, nullptr);
}

gboolean OnMainWindowDeleteEvent(GtkWidget* widget,
                                 GdkEvent* event,
                                 gpointer user_data) {
  (void)event;
  auto* state = static_cast<LinuxCapturePluginState*>(user_data);
  if (state != nullptr && state->close_to_tray && !state->shutting_down) {
    gtk_widget_hide(widget);
    return TRUE;
  }
  return FALSE;
}

void OnMainWindowDestroy(GtkWidget* widget, gpointer user_data) {
  (void)widget;
  auto* state = static_cast<LinuxCapturePluginState*>(user_data);
  if (state == nullptr) {
    return;
  }
  // Gene - Dec, 26, 2026: dispose plugin on window destroy before FlView tears down FlTextureRegistrar
  // state->main_window = nullptr;
  // state->delete_handler_id = 0;
  // state->destroy_handler_id = 0;
  state->main_window = nullptr;
  state->delete_handler_id = 0;
  state->destroy_handler_id = 0;
  if (g_plugin && g_plugin.get() == state) {
    LinuxCapturePluginDispose();
  }
}

void OnMethodCall(FlMethodChannel* channel,
                  FlMethodCall* method_call,
                  gpointer user_data) {
  (void)channel;
  auto* state = static_cast<LinuxCapturePluginState*>(user_data);
  if (state == nullptr || method_call == nullptr) {
    return;
  }

  const gchar* method = fl_method_call_get_name(method_call);
  if (method == nullptr) {
    return;
  }
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (std::strcmp(method, "setMainWindowVisible") == 0) {
    const bool visible = LookupBoolArg(args, "visible", true);
    if (state->main_window != nullptr && GTK_IS_WIDGET(state->main_window)) {
      if (visible) {
        gtk_widget_show(GTK_WIDGET(state->main_window));
        gtk_window_present(state->main_window);
      } else {
        gtk_widget_hide(GTK_WIDGET(state->main_window));
      }
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "isMainWindowFrontmost") == 0) {
    gboolean active = FALSE;
    if (state->main_window != nullptr && GTK_IS_WIDGET(state->main_window)) {
      active = gtk_window_is_active(state->main_window);
    }
    g_autoptr(FlValue) result = fl_value_new_bool(active != FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "setWindowTheme") == 0) {
    const bool dark_mode = LookupBoolArg(args, "darkMode", false);
    GtkSettings* settings = gtk_settings_get_default();
    if (settings != nullptr) {
      g_object_set(settings, "gtk-application-prefer-dark-theme",
                   dark_mode ? TRUE : FALSE, nullptr);
    }
    // Gene - Dec, 26, 2026: sync theme changes to quick-access overlay cards
    if (state->quick_access_manager != nullptr) {
      state->quick_access_manager->SetDarkMode(dark_mode);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "setCloseToTray") == 0) {
    state->close_to_tray = LookupBoolArg(args, "enabled", false);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "pinImage") == 0) {
    std::string pin_id;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP &&
        state->pin_manager != nullptr) {
      FlValue* bytes_val = fl_value_lookup_string(args, "bytes");
      if (bytes_val != nullptr &&
          fl_value_get_type(bytes_val) == FL_VALUE_TYPE_UINT8_LIST) {
        const uint8_t* bytes = fl_value_get_uint8_list(bytes_val);
        const size_t length = fl_value_get_length(bytes_val);
        std::string title;
        FlValue* title_val = fl_value_lookup_string(args, "title");
        if (title_val != nullptr &&
            fl_value_get_type(title_val) == FL_VALUE_TYPE_STRING) {
          const gchar* raw_title = fl_value_get_string(title_val);
          if (raw_title != nullptr) {
            title = raw_title;
          }
        }
        if (bytes != nullptr && length > 0) {
          pin_id = state->pin_manager->CreatePin(bytes, length, title);
        }
      }
    }
    g_autoptr(FlValue) result = pin_id.empty()
                                    ? fl_value_new_null()
                                    : fl_value_new_string(pin_id.c_str());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "closeAllPins") == 0) {
    const int closed =
        (state->pin_manager != nullptr) ? state->pin_manager->CloseAll() : 0;
    g_autoptr(FlValue) result = fl_value_new_int(static_cast<int64_t>(closed));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  // Gene - Dec, 26, 2026: quick-access overlay and video player MethodChannel handlers
  } else if (std::strcmp(method, "showQuickAccessOverlay") == 0 ||
             std::strcmp(method, "showQuickAccessCard") == 0) {
    const std::string id = LookupStringArg(args, "id");
    const std::string image_path = LookupStringArg(args, "imagePath");
    const std::string title =
        LookupStringArg(args, "title", "SnipSnap Capture");
    const std::string subtitle = HasArg(args, "initialBadge")
                                     ? LookupStringArg(args, "initialBadge")
                                     : LookupStringArg(args, "subtitle");
    const bool dark_mode = HasArg(args, "isDark")
                               ? LookupBoolArg(args, "isDark", false)
                               : LookupBoolArg(args, "darkMode", false);
    const int auto_dismiss_ms =
        HasArg(args, "autoDismissMs")
            ? static_cast<int>(LookupIntArg(args, "autoDismissMs", 8000))
            : static_cast<int>(LookupIntArg(args, "autoDismissSeconds", 8) *
                               1000);
    const int max_cards =
        static_cast<int>(LookupIntArg(args, "maxVisibleCards", 3));
    const bool shown =
        (state->quick_access_manager != nullptr) &&
        state->quick_access_manager->ShowCard(id, image_path, title, subtitle,
                                              auto_dismiss_ms, dark_mode,
                                              max_cards);
    g_autoptr(FlValue) result = fl_value_new_bool(shown ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (std::strcmp(method, "dismissQuickAccessOverlay") == 0 ||
             std::strcmp(method, "dismissQuickAccessCard") == 0) {
    const std::string id = LookupStringArg(args, "id");
    if (state->quick_access_manager != nullptr && !id.empty()) {
      state->quick_access_manager->DismissCard(id, false);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "dismissAllQuickAccessOverlays") == 0 ||
             std::strcmp(method, "dismissAllQuickAccessCards") == 0) {
    if (state->quick_access_manager != nullptr) {
      state->quick_access_manager->DismissAll(false);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "showQuickAccessFeedback") == 0 ||
             std::strcmp(method, "showQuickAccessToast") == 0) {
    const std::string id = LookupStringArg(args, "id");
    const std::string message = LookupStringArg(args, "message");
    if (state->quick_access_manager != nullptr && !id.empty() &&
        !message.empty()) {
      state->quick_access_manager->ShowToast(id, message);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "createVideoPlayer") == 0) {
    const std::string video_path = LookupStringArg(args, "videoPath");
    LinuxVideoPlayerManager::CreatedPlayerInfo info;
    if (state->video_player_manager != nullptr && !video_path.empty()) {
      info = state->video_player_manager->CreatePlayer(video_path);
    }
    if (!info.ok || info.texture_id <= 0) {
      g_autoptr(FlValue) result = fl_value_new_null();
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    } else {
      g_autoptr(FlValue) result = fl_value_new_map();
      fl_value_set_string_take(result, "textureId",
                               fl_value_new_int(info.texture_id));
      fl_value_set_string_take(
          result, "width", fl_value_new_int(static_cast<int64_t>(info.width)));
      fl_value_set_string_take(
          result, "height",
          fl_value_new_int(static_cast<int64_t>(info.height)));
      fl_value_set_string_take(result, "durationMs",
                               fl_value_new_int(info.duration_ms));
      fl_value_set_string_take(
          result, "hasAudio", fl_value_new_bool(info.has_audio ? TRUE : FALSE));
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    }
  } else if (std::strcmp(method, "playVideo") == 0) {
    if (state->video_player_manager != nullptr) {
      state->video_player_manager->Play(LookupIntArg(args, "textureId", -1));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "pauseVideo") == 0) {
    if (state->video_player_manager != nullptr) {
      state->video_player_manager->Pause(LookupIntArg(args, "textureId", -1));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "seekVideo") == 0) {
    if (state->video_player_manager != nullptr) {
      state->video_player_manager->Seek(LookupIntArg(args, "textureId", -1),
                                        LookupIntArg(args, "positionMs", 0));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "setVideoVolume") == 0) {
    if (state->video_player_manager != nullptr) {
      state->video_player_manager->SetVolume(
          LookupIntArg(args, "textureId", -1),
          LookupDoubleArg(args, "volume", 1.0));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "setVideoMuted") == 0) {
    if (state->video_player_manager != nullptr) {
      state->video_player_manager->SetMuted(
          LookupIntArg(args, "textureId", -1),
          LookupBoolArg(args, "muted", false));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "setVideoSpeed") == 0) {
    if (state->video_player_manager != nullptr) {
      state->video_player_manager->SetSpeed(
          LookupIntArg(args, "textureId", -1),
          LookupDoubleArg(args, "speed", 1.0));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "disposeVideoPlayer") == 0) {
    if (state->video_player_manager != nullptr) {
      state->video_player_manager->Dispose(
          LookupIntArg(args, "textureId", -1));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (std::strcmp(method, "releaseVideoPlayersForPath") == 0) {
    if (state->video_player_manager != nullptr) {
      state->video_player_manager->ReleaseForPath(
          LookupStringArg(args, "filePath"));
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to method call %s: %s", method,
              error != nullptr ? error->message : "unknown error");
  }
}

}  // namespace

void LinuxCapturePluginRegister(FlView* view, GtkWindow* main_window) {
  if (view == nullptr || main_window == nullptr) {
    return;
  }

  LinuxCapturePluginDispose();

  FlEngine* engine = fl_view_get_engine(view);
  if (engine == nullptr) {
    return;
  }
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  FlTextureRegistrar* registrar = fl_engine_get_texture_registrar(engine);

  auto state = std::make_unique<LinuxCapturePluginState>();
  state->texture_registrar = registrar;
  state->main_window = main_window;
  state->pin_manager = std::make_unique<LinuxPinWindowManager>();
  // Gene - Dec, 26, 2026: initialize quick-access overlay and video player managers
  state->quick_access_manager = std::make_unique<LinuxQuickAccessManager>(
      [](const std::string& id, const std::string& action) {
        g_autoptr(FlValue) args = fl_value_new_map();
        fl_value_set_string_take(args, "id", fl_value_new_string(id.c_str()));
        fl_value_set_string_take(args, "action",
                                 fl_value_new_string(action.c_str()));
        EmitMethod("onQuickAccessAction", args);
      });
  state->video_player_manager = std::make_unique<LinuxVideoPlayerManager>(
      registrar,
      [](int64_t texture_id, int64_t position_ms, bool is_playing) {
        g_autoptr(FlValue) args = fl_value_new_map();
        fl_value_set_string_take(args, "textureId",
                                 fl_value_new_int(texture_id));
        fl_value_set_string_take(args, "positionMs",
                                 fl_value_new_int(position_ms));
        fl_value_set_string_take(args, "isPlaying",
                                 fl_value_new_bool(is_playing ? TRUE : FALSE));
        EmitMethod("onVideoPlayerProgress", args);
      },
      [](int64_t texture_id) {
        g_autoptr(FlValue) args = fl_value_new_map();
        fl_value_set_string_take(args, "textureId",
                                 fl_value_new_int(texture_id));
        EmitMethod("onVideoPlayerCompleted", args);
      });

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  state->channel = fl_method_channel_new(messenger, "snipsnap/capture",
                                         FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(state->channel, OnMethodCall,
                                            state.get(), nullptr);

  state->delete_handler_id =
      g_signal_connect(main_window, "delete-event",
                       G_CALLBACK(OnMainWindowDeleteEvent), state.get());
  state->destroy_handler_id =
      g_signal_connect(main_window, "destroy",
                       G_CALLBACK(OnMainWindowDestroy), state.get());

  g_plugin = std::move(state);
}

void LinuxCapturePluginDispose() {
  if (!g_plugin) {
    return;
  }

  g_plugin->shutting_down = true;

  if (g_plugin->main_window != nullptr &&
      GTK_IS_WIDGET(g_plugin->main_window)) {
    if (g_plugin->delete_handler_id != 0) {
      g_signal_handler_disconnect(g_plugin->main_window,
                                  g_plugin->delete_handler_id);
      g_plugin->delete_handler_id = 0;
    }
    if (g_plugin->destroy_handler_id != 0) {
      g_signal_handler_disconnect(g_plugin->main_window,
                                  g_plugin->destroy_handler_id);
      g_plugin->destroy_handler_id = 0;
    }
  }
  g_plugin->main_window = nullptr;

  // Gene - Dec, 26, 2026: tear down video players and quick-access overlays before closing channel
  if (g_plugin->video_player_manager != nullptr) {
    g_plugin->video_player_manager->DisposeAll();
    g_plugin->video_player_manager.reset();
  }
  if (g_plugin->quick_access_manager != nullptr) {
    g_plugin->quick_access_manager->DismissAll(false);
    g_plugin->quick_access_manager.reset();
  }
  g_plugin->pin_manager.reset();

  if (g_plugin->channel != nullptr) {
    fl_method_channel_set_method_call_handler(g_plugin->channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&g_plugin->channel);
  }
  g_plugin->texture_registrar = nullptr;
  g_plugin.reset();
}
