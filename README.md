<p align="center">
  <img src="assets/icon/app_icon.png" alt="SnipSnap Logo" width="128" height="128" />
</p>

<h1 align="center">SnipSnap</h1>

<p align="center">
  <b>Desktop screen capture, vector annotation, screen recording, and local OCR built with Flutter.</b><br>
  Runs on macOS, Windows, and Linux. Local storage, no cloud uploads, no telemetry.
</p>

<p align="center">
  <a href="https://github.com/bluegene37/snipsnap/actions/workflows/ci.yml"><img src="https://github.com/bluegene37/snipsnap/actions/workflows/ci.yml/badge.svg" alt="CI Status" /></a>
  <a href="https://flutter.dev"><img src="https://img.shields.io/badge/Flutter-3.50+-02569B.svg?logo=flutter" alt="Flutter" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-blue.svg" alt="License" /></a>
  <!-- Gene - Dec, 29, 2026: bump version badge to 1.0.20 -->
  <!-- <a href="RELEASING.md"><img src="https://img.shields.io/badge/Version-1.0.19-orange.svg" alt="Version" /></a> -->
  <a href="RELEASING.md"><img src="https://img.shields.io/badge/Version-1.0.20-orange.svg" alt="Version" /></a>
  <a href="#downloads--installation"><img src="https://img.shields.io/badge/Platforms-macOS%20|%20Windows%20|%20Linux-lightgrey.svg" alt="Platforms" /></a>
</p>

## Features

- **Screen Capture**: Area snip (`Ctrl+Shift+X`), full-screen capture, 3-second timer capture, and panoramic scrolling capture backed by a Rust stitcher. High-DPI scaling keeps captures and annotations aligned across displays.
- **Screen Recording & Video Editing (macOS and Windows)**: Record an area or the full screen to H.264 MP4 with optional microphone audio, system audio, cursor capture, and click highlights. Play clips in the built-in native player, trim or cut segments, restore the original recording, save a trimmed copy, grab a frame into the image editor, or export animated GIFs.
- **Vector Annotations & Image Editing**:
  - Arrows (straight and curved) and lines with proportional arrowheads and direct endpoint handles
  - Eight shapes (rectangle, ellipse, triangle, diamond, pentagon, hexagon, star, and speech bubble) with stroke, fill, and opacity controls
  - Freehand pen, translucent highlighter, and numbered step counter badges
  - Text labels, pixel ruler, flood fill, eyedropper color picker, and blur/pixelate/solid redaction
  - Cut-and-move image patches, crop and transparent canvas expansion, and pasting or inserting images onto the active canvas
- **On-Device OCR (macOS and Windows)**: Extract text from a dragged region or the full screenshot using Apple Vision on macOS and `Windows.Media.Ocr` on Windows. Extracted text copies to the clipboard automatically and can be inserted as a text annotation.
- **Floating Screen Pins (macOS and Windows)**: Pin the active capture into a borderless always-on-top reference window with `Cmd+Shift+T` / `Ctrl+Shift+T`. Adjust opacity, resize with locked aspect ratio, toggle Always on Top, reset size, or close pins from the hover controls or right-click menu.
- **Local SQLite Capture Library**: Captures, videos, and annotations stay on your machine in a Drift/SQLite database. The bottom tray shows the last 7 days, and the Archive browser groups older items by date with title, date, and media-type filtering.
- **Export & Save-As Framing**: Copy directly to the clipboard or save as PNG, JPEG (with quality slider), or single-page PDF (`Match Image`, `A4 Paper`, or `US Letter`). Optional framing inside Save As adds padding (`32px`/`64px`), rounded corners (`12px`/`24px`), drop shadows, and five gradient backgrounds.

## Downloads & Installation

Release packages are published on [GitHub Releases](https://github.com/bluegene37/snipsnap/releases/latest) (macOS and Linux) and the Microsoft Store (Windows).

| Platform | Format | Where to Get It | Build Command |
| --- | --- | --- | --- |
| **macOS** (13.0+) | `.dmg` (signed & notarized) | [GitHub Releases](https://github.com/bluegene37/snipsnap/releases/latest) | `bash scripts/build_macos_dmg.sh` |
| **Windows** (10/11) | Microsoft Store MSIX | Microsoft Store (`genexis.dev.SnipSnap`) | `dart run msix:create --store` |
| **Linux** (x86_64) | `.deb` / `.tar.gz` | [GitHub Releases](https://github.com/bluegene37/snipsnap/releases/latest) | `bash scripts/build_linux_packages.sh` |

Note: Linux builds support screenshots, annotation, clipboard (Wayland/X11 CLI fallbacks), and export. Screen recording and OCR are currently macOS and Windows only.

Local non-Store Windows builds can still package an Inno Setup `.exe` installer with `dart run inno_bundle:build --release --no-app`, though automated releases publish the Store MSIX.

## Default Keyboard Shortcuts

On Windows and Linux, `Cmd` maps to `Ctrl`. Global capture hotkeys can be changed in the Keyboard Shortcuts dialog from the overflow menu.

| Shortcut | Action |
| --- | --- |
| `Ctrl+Shift+X` | Interactive Area Snip |
| `Cmd+Shift+2` / `Ctrl+Shift+2` | Full Screen Snip |
| `Cmd+Shift+6` / `Ctrl+Shift+6` | 3-Second Timer Snip |
| `Cmd+Shift+P` / `Ctrl+Shift+P` | Panoramic Scrolling Capture |
| `Cmd+Shift+R` / `Ctrl+Shift+R` | Record Area Video |
| `Cmd+Shift+7` / `Ctrl+Shift+7` | Record Full Screen Video |
| `V` / `S` | Select & Cut-and-Move Tool |
| `P` | Freehand Pen Tool |
| `L` | Line Tool |
| `A` | Arrow Tool |
| `R` / `U` | Shape Tool |
| `H` | Highlighter Tool |
| `T` | Text Tool |
| `N` / `1` | Step Counter Badge Tool |
| `B` | Blur / Pixelate Redaction Tool |
| `M` | Pixel Ruler Tool |
| `G` | Flood Fill Tool |
| `I` | Color Picker Eyedropper |
| `C` | Crop & Expand Canvas Tool |
| `E` | Extract Text (OCR) Tool |
| `Cmd+O` / `Ctrl+O` | Open Image File |
| `Cmd+V` / `Ctrl+V` | Paste Image (onto canvas or as new capture) |
| `Cmd+C` / `Ctrl+C` | Copy Canvas to Clipboard |
| `Cmd+S` / `Ctrl+S` | Save As (PNG / JPEG / PDF) |
| `Cmd+Z` / `Ctrl+Z` | Undo |
| `Cmd+Shift+Z` / `Ctrl+Shift+Z` | Redo |
| `Cmd+Shift+F` / `Ctrl+Shift+F` | Flatten Annotations |
| `Cmd+Shift+K` / `Ctrl+Shift+K` | Clear All Annotations |
| `Cmd+Shift+T` / `Ctrl+Shift+T` | Pin Active Capture to Screen |
| `Cmd+H` / `Ctrl+H` | Toggle Screenshots Tray |
| `F1` | User Guide & Manual |
| `Delete` / `Backspace` | Delete Selected Annotation |

## Local Development

### Prerequisites

- [Flutter SDK](https://flutter.dev/docs/get-started/install) (3.50+ recommended)
- Rust toolchain (`cargo`) for `native/snipsnap_core`
- **macOS**: Xcode 14+ and Command Line Tools (deployment target 13.0 for ScreenCaptureKit)
- **Windows**: Visual Studio 2022 (Desktop development with C++) and optionally Inno Setup 6
- **Linux**: `sudo apt-get install clang cmake ninja-build pkg-config libgtk-3-dev libkeybinder-3.0-dev libsqlite3-dev`

### Setup & Run

```bash
git clone https://github.com/bluegene37/snipsnap.git
cd snipsnap

# Build the Rust native core
cargo build --manifest-path native/snipsnap_core/Cargo.toml --release

# Install Dart dependencies and run Drift codegen
flutter pub get
dart run build_runner build --delete-conflicting-outputs

# Launch on your desktop platform
flutter run

# Format, analyze, and test
dart format --output=none --set-exit-if-changed .
flutter analyze --fatal-infos
flutter test
cargo test --manifest-path native/snipsnap_core/Cargo.toml --release
```

## CI/CD & Releases

Workflows live under `.github/workflows/`:
- `ci.yml` runs Rust tests, formatting checks, static analysis, Flutter tests, and release builds on Windows, macOS, and Linux (Linux is currently non-blocking).
- `release.yml` runs on `v*` tags or manual dispatch to produce the signed and notarized macOS `.dmg`, the Microsoft Store MSIX (with optional automated Partner Center publish), and optional Linux `.deb` and `.tar.gz` bundles.

See [RELEASING.md](RELEASING.md) for version bumping and signing instructions.

## Security & Privacy

Captures, recordings, annotations, and OCR stay on your machine. Update checks contact GitHub Releases only in direct-download builds; Microsoft Store builds disable the updater at compile time (`SNIPSNAP_STORE=true`). See [SECURITY.md](SECURITY.md) for details.

## License

SnipSnap is licensed under the [MIT License](LICENSE).
Copyright 2026 genexis.dev.
