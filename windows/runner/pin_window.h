// Gene - Dec, 20, 2026: native Win32 floating always-on-top pin window interface
#ifndef RUNNER_PIN_WINDOW_H_
#define RUNNER_PIN_WINDOW_H_

#include <cstdint>
#include <string>
#include <vector>

std::string CreateFloatingPinWindow(const std::vector<uint8_t>& png_bytes,
                                    const std::string& title);
int CloseAllFloatingPinWindows();
int GetFloatingPinCount();

#endif  // RUNNER_PIN_WINDOW_H_
