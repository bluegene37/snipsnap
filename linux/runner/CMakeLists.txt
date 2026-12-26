cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
# Gene - Dec, 26, 2026: add linux_capture_plugin.cc and linux_pin_window.cc to runner target
# add_executable(${BINARY_NAME}
#   "main.cc"
#   "my_application.cc"
#   "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
# )
# Gene - Dec, 26, 2026: add linux_quick_access_overlay.cc and linux_video_player.cc to runner target
# add_executable(${BINARY_NAME}
#   "main.cc"
#   "my_application.cc"
#   "linux_capture_plugin.cc"
#   "linux_pin_window.cc"
#   "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
# )
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "linux_capture_plugin.cc"
  "linux_pin_window.cc"
  "linux_quick_access_overlay.cc"
  "linux_video_player.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})
# Gene - Dec, 26, 2026: enable C++17 for Linux capture plugin
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_17)

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK)
# Gene - Dec, 26, 2026: link pthread for runner
target_link_libraries(${BINARY_NAME} PRIVATE pthread)

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Gene - Dec, 02, 2026: Build Rust snipsnap_core cdylib (libsnipsnap_core.so) for Linux so dart:ffi native pixel acceleration works seamlessly in Linux bundles.
find_program(CARGO_EXECUTABLE NAMES cargo PATHS "$ENV{HOME}/.cargo/bin")
if(CARGO_EXECUTABLE)
  set(SNIPSNAP_CORE_MANIFEST "${CMAKE_CURRENT_SOURCE_DIR}/../../native/snipsnap_core/Cargo.toml")
  set(SNIPSNAP_CORE_TARGET_DIR "${CMAKE_CURRENT_BINARY_DIR}/rust_target")
  set(SNIPSNAP_CORE_SO "${SNIPSNAP_CORE_TARGET_DIR}/release/libsnipsnap_core.so")
  add_custom_command(
    OUTPUT "${SNIPSNAP_CORE_SO}"
    COMMAND "${CARGO_EXECUTABLE}" build --manifest-path "${SNIPSNAP_CORE_MANIFEST}" --release --target-dir "${SNIPSNAP_CORE_TARGET_DIR}"
    DEPENDS
      "${SNIPSNAP_CORE_MANIFEST}"
      "${CMAKE_CURRENT_SOURCE_DIR}/../../native/snipsnap_core/include/snipsnap_core.h"
      "${CMAKE_CURRENT_SOURCE_DIR}/../../native/snipsnap_core/src/lib.rs"
      "${CMAKE_CURRENT_SOURCE_DIR}/../../native/snipsnap_core/src/capture_ops.rs"
      "${CMAKE_CURRENT_SOURCE_DIR}/../../native/snipsnap_core/src/stitcher.rs"
      "${CMAKE_CURRENT_SOURCE_DIR}/../../native/snipsnap_core/src/image_ops.rs"
      "${CMAKE_CURRENT_SOURCE_DIR}/../../native/snipsnap_core/src/ffi.rs"
    COMMENT "Building Rust snipsnap_core shared library for Linux"
    VERBATIM
  )
  add_custom_target(snipsnap_core_rust ALL DEPENDS "${SNIPSNAP_CORE_SO}")
  add_dependencies(${BINARY_NAME} snipsnap_core_rust)
  set(SNIPSNAP_CORE_SO "${SNIPSNAP_CORE_SO}" PARENT_SCOPE)
else()
  message(WARNING "cargo not found; Linux bundle will run with Dart fallback instead of Rust libsnipsnap_core.so")
endif()
