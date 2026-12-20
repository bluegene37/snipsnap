// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart';
import '../../models/manual_topic.dart';

/// Centralized repository for all user manual guides and documentation in SnipSnap.
class UserManualData {
  UserManualData._();

  // Gene - Dec, 20, 2026: sync manual topics with v1.0.18 features (drop screen pinning, add scrolling capture, recording, PDF, and archive)
  // Previous manual included screen_pinning, right-panel framing presets, and inline OCR editing claims that were not in the app.
  static const List<ManualTopic> topics = [
    ManualTopic(
      id: 'getting_started',
      title: 'Getting Started',
      subtitle: 'Overview, core workflow, and canvas navigation',
      icon: Icons.rocket_launch_rounded,
      badge: 'Start Here',
      keywords: [
        'overview',
        'quickstart',
        'zoom',
        'pan',
        'open',
        'paste',
        'insert',
        'clipboard',
        'archive',
        'tray',
        'workflow',
      ],
      sections: [
        ManualSection(
          title: 'Welcome to SnipSnap',
          description:
              'SnipSnap is a desktop screen capture, annotation, and recording app built with Flutter and local SQLite storage. It covers area, full-screen, timer, and scrolling capture, screen recording on macOS and Windows, vector annotations, on-device OCR, and PNG, JPEG, or PDF export.',
          tags: ['Overview', 'Desktop'],
        ),
        ManualSection(
          title: 'Core 3-Step Workflow',
          description: 'Most captures follow the same short flow:',
          steps: [
            'Capture or Import: Press Ctrl+Shift+X (or click Area Snip), start a recording from the Capture Modes menu, or open an image from disk.',
            'Annotate or Trim: Add arrows, shapes, step badges, text, or blur on screenshots. On videos, scrub, trim, cut segments, grab a frame, or export a GIF.',
            'Copy or Save: Press Cmd+C to copy the image to your clipboard, or Cmd+S to save as PNG, JPEG, or PDF with optional framing.',
          ],
          shortcuts: ['Ctrl+Shift+X', 'Cmd+C', 'Cmd+S'],
        ),
        ManualSection(
          title: 'Canvas Zoom & Panning',
          description: 'Move around high-resolution or tall captures with:',
          steps: [
            'Zoom In / Out: Scroll with the mouse wheel or pinch on a trackpad. Standard captures zoom from 20% to 400%, and tall scrolling captures unlock higher zoom levels.',
            'Pan Canvas: Hold Spacebar and drag, drag with the middle mouse button, or use PageUp, PageDown, Home, End, and arrow keys on long images.',
            'Reset Zoom: Click the zoom percentage readout in the top bar to snap back to 100%.',
          ],
          tip:
              'Zooming in helps when placing arrows, rulers, or small text labels on dense screens.',
        ),
        ManualSection(
          title: 'Importing Images, Clipboard & History',
          description:
              'Bring existing images into the editor or reopen older captures at any time:',
          steps: [
            'Open Image: Click Open in the header bar or press Cmd+O to load a PNG, JPEG, WebP, or BMP file.',
            'Paste from Clipboard: Press Cmd+V to paste a clipboard image onto the active canvas as a movable layer, or open it as a new capture when nothing is loaded. Use the Capture Modes menu to choose either behavior.',
            'Insert Image: Click Image at the bottom of the left tool rail (or in the Capture Modes menu) to overlay another image file onto the active canvas.',
            'Gallery Tray & Archive: The bottom tray shows the last 7 days of captures. Click Older Captures to browse older items by date and filter by title, date, or media type.',
          ],
          shortcuts: ['Cmd+O', 'Cmd+V'],
        ),
      ],
    ),
    ManualTopic(
      id: 'capture_modes',
      title: 'Screen Capture & DPI',
      subtitle:
          'Area, full screen, timer, scrolling capture, and high-DPI scaling',
      icon: Icons.camera_alt_rounded,
      keywords: [
        'snip',
        'capture',
        'fullscreen',
        'area',
        'region',
        'timer',
        'scrolling',
        'panoramic',
        'long',
        'retina',
        'dpi',
        'display',
        'monitor',
      ],
      sections: [
        ManualSection(
          title: 'Interactive Area Snip',
          description:
              'Drag a selection across any part of your screen. The overlay dims the desktop, shows pixel dimensions, and lets you switch to scrolling capture or video recording before confirming.',
          steps: [
            'Click Area Snip in the header bar or press Ctrl+Shift+X.',
            'Drag across the area you want to capture, then adjust edges if needed.',
            'Confirm to load the screenshot into the editor, or press ESC to cancel.',
          ],
          shortcuts: ['Ctrl+Shift+X', 'ESC'],
        ),
        ManualSection(
          title: 'Full Screen Snip',
          description:
              'Capture the display in a single shortcut without drawing a selection.',
          shortcuts: ['Cmd+Shift+2'],
        ),
        ManualSection(
          title: '3-Second Timer Snip',
          description:
              'Waits 3 seconds before capturing the full screen, giving you time to open menus, hover tooltips, or popovers.',
          tip:
              'Use Timer Snip for transient UI states that close when you click away.',
          shortcuts: ['Cmd+Shift+6'],
        ),
        ManualSection(
          title: 'Panoramic Scrolling Capture',
          description:
              'Capture tall pages, chats, or long documents by stitching frames together as you scroll with the native Rust stitcher.',
          steps: [
            'Choose Scrolling Capture from the Capture Modes menu, press Cmd+Shift+P, or click Scroll from the interactive capture overlay.',
            'Scroll slowly down (or horizontally) inside the selected region while watching the floating HUD.',
            'Click Done (or press ESC to cancel) to open the stitched image in the editor.',
          ],
          shortcuts: ['Cmd+Shift+P', 'ESC'],
        ),
        ManualSection(
          title: 'Retina & High-DPI Display Awareness',
          description:
              'SnipSnap reads screen buffers at native device pixel ratios (2.0x on macOS Retina, 1.25x to 2.5x on Windows). Annotation coordinates are stored in image pixels so marks stay aligned across window resizes and exports.',
          tags: ['High-DPI', 'Retina 2x/3x'],
        ),
      ],
    ),
    ManualTopic(
      id: 'annotation_tools',
      title: 'Annotation & Drawing Tools',
      subtitle:
          'Selection, shapes, arrows, step markers, blur, crop, and highlighters',
      icon: Icons.draw_rounded,
      badge: 'Core Tools',
      keywords: [
        'select',
        'cut',
        'patch',
        'arrow',
        'shape',
        'rectangle',
        'oval',
        'step',
        'marker',
        'number',
        'badge',
        'text',
        'blur',
        'pixelate',
        'redaction',
        'highlighter',
        'pen',
        'ruler',
        'fill',
        'crop',
        'expand',
        'color',
        'eyedropper',
      ],
      sections: [
        ManualSection(
          title: 'Select & Cut-and-Move',
          description:
              'Select existing annotations to move, resize, restyle, or delete them. You can also drag a marquee on the image to copy or cut a region into a movable image patch layer.',
          shortcuts: ['V', 'S'],
        ),
        ManualSection(
          title: 'Vector Arrows & Lines',
          description:
              'Draw straight or curved directional arrows and lines. Arrowheads scale with your chosen stroke width, and endpoints can be dragged directly.',
          steps: [
            'Select the Arrow tool from the left toolbar (shortcut: A) or Line (shortcut: L).',
            'Click at the start point and drag to the target.',
            'Adjust stroke width, line style, and color in the Tool Properties panel on the right.',
          ],
          shortcuts: ['A', 'L'],
        ),
        ManualSection(
          title: 'Shapes & Speech Bubbles',
          description:
              'Draw rectangles, ellipses, triangles, diamonds, pentagons, hexagons, stars, or speech bubbles. Use the small arrow on the Shape button to switch shape kinds.',
          shortcuts: ['R', 'U'],
        ),
        ManualSection(
          title: 'Step Counter Badges (1, 2, 3...)',
          description:
              'Place numbered circle badges for tutorials and bug reports. Each click increments the next number automatically.',
          steps: [
            'Select the Step tool from the toolbar (shortcut: N).',
            'Click each UI element in order.',
            'Adjust badge color or size in the Tool Properties panel.',
          ],
          shortcuts: ['N'],
        ),
        ManualSection(
          title: 'Text Labels',
          description:
              'Place vector text anywhere on the canvas. Adjust font size, color, and background styling from the properties panel.',
          shortcuts: ['T'],
        ),
        ManualSection(
          title: 'Freehand Pen & Highlighter',
          description:
              'Sketch freehand strokes with the Pen tool or mark passages with the translucent Highlighter tool.',
          shortcuts: ['P', 'H'],
        ),
        ManualSection(
          title: 'Blur & Pixelate Redaction',
          description:
              'Hide passwords, tokens, email addresses, or other private details before sharing a screenshot.',
          steps: [
            'Select the Blur tool (shortcut: B).',
            'Drag a box over the area you want to cover.',
            'Pick Gaussian blur, pixelate, or solid fill in the properties panel.',
          ],
          shortcuts: ['B'],
        ),
        ManualSection(
          title: 'Pixel Ruler & Measurement',
          description:
              'Measure exact pixel distance, width, and height between elements on the capture.',
          shortcuts: ['M'],
        ),
        ManualSection(
          title: 'Color Bucket Fill & Eyedropper',
          description:
              'Flood-fill connected or matching regions with your active color (G), or sample a pixel color directly from the canvas (I).',
          shortcuts: ['G', 'I'],
        ),
        ManualSection(
          title: 'Crop & Expand Canvas',
          description:
              'Drag inward to crop the image, or drag past the image edge to expand the canvas onto a transparent background. Annotations stay editable when expanding.',
          shortcuts: ['C'],
        ),
      ],
    ),
    ManualTopic(
      id: 'ocr_text',
      title: 'OCR Text Recognition',
      subtitle: 'Extract and copy text locally on macOS and Windows',
      icon: Icons.document_scanner_rounded,
      badge: 'On-Device OCR',
      keywords: [
        'ocr',
        'text',
        'extract',
        'recognition',
        'copy',
        'scan',
        'read',
        'clipboard',
        'vision',
      ],
      sections: [
        ManualSection(
          title: 'Extracting Text with the OCR Tool',
          description:
              'Pull text out of screenshots, error dialogs, terminal output, or scanned docs using Apple Vision on macOS and Windows.Media.Ocr on Windows. Linux does not currently include an OCR backend.',
          steps: [
            'Click Extract in the left toolbar or press E.',
            'Drag a box over a specific area, or click once to scan the whole image.',
            'Extracted text is copied to your clipboard automatically and shown in the Extracted text panel.',
          ],
          shortcuts: ['E'],
        ),
        ManualSection(
          title: 'Extracted Text Panel',
          description:
              'Highlight any part of the text directly in the panel, click Copy to copy the full result again, or click Insert to place the text onto the canvas as a text annotation.',
          tip:
              'All OCR runs locally on your device. No image data is sent to a remote server.',
        ),
      ],
    ),
    ManualTopic(
      id: 'canvas_framing',
      title: 'Export, PDF & Framing',
      subtitle: 'Save as PNG, JPEG, or PDF with optional padding and gradients',
      icon: Icons.wallpaper_rounded,
      keywords: [
        'export',
        'save',
        'png',
        'jpeg',
        'jpg',
        'pdf',
        'a4',
        'letter',
        'frame',
        'framing',
        'padding',
        'margin',
        'shadow',
        'radius',
        'rounded',
        'gradient',
        'background',
      ],
      sections: [
        ManualSection(
          title: 'Export Formats (Save As)',
          description:
              'Press Cmd+S or click Save As in the header bar to pick a filename, destination folder, and output format.',
          steps: [
            'PNG (.png): Lossless image output, best for UI screenshots and sharp text.',
            'JPEG (.jpg): Adjustable quality slider for smaller file sizes.',
            'PDF (.pdf): Single-page document export with Match Image, A4 Paper, or US Letter sizing and optional margins.',
          ],
          shortcuts: ['Cmd+S'],
        ),
        ManualSection(
          title: 'Social Framing & Padding',
          description:
              'Inside the Save As dialog, expand Social Framing & Padding to add a studio border to your exported file:',
          steps: [
            'Padding: Choose None, 32px, or 64px around the screenshot.',
            'Corner Radius: Choose Sharp, 12px, or 24px (defaults to 12px when padding is enabled).',
            'Drop Shadow: Toggle a soft shadow under the screenshot.',
            'Background Gradient: Pick one of the 5 built-in gradient swatches.',
          ],
        ),
      ],
    ),
    ManualTopic(
      id: 'screen_recording',
      title: 'Screen Recording & Video',
      subtitle: 'Record MP4 video, trim clips, grab frames, and export GIFs',
      icon: Icons.videocam_rounded,
      keywords: [
        'video',
        'record',
        'recording',
        'mp4',
        'audio',
        'microphone',
        'system audio',
        'trim',
        'cut',
        'gif',
        'frame',
        'cursor',
        'clicks',
      ],
      sections: [
        ManualSection(
          title: 'Recording Area or Full Screen',
          description:
              'Record H.264 MP4 clips on macOS and Windows with optional microphone narration, system audio, cursor capture, and click highlights. Screen recording is not yet available on Linux.',
          steps: [
            'Open the Capture Modes menu or press Cmd+Shift+R for Area Video or Cmd+Shift+7 for Full Screen Video.',
            'Toggle Microphone Audio or System Audio from the Capture Modes menu or the recording overlay.',
            'Pause, mute mic, restart, or stop from the header recording pill or the native floating HUD.',
          ],
          shortcuts: ['Cmd+Shift+R', 'Cmd+Shift+7'],
        ),
        ManualSection(
          title: 'Built-In Video Player & Editing',
          description:
              'Select a recorded video in the gallery tray to play it with the native video player, scrub the timeline, adjust volume, and edit the clip:',
          steps: [
            'Trim & Cut: Narrow the start/end handles to trim, or cut out a middle section. You can undo back to the original clip or save a trimmed copy.',
            'Grab Frame: Capture the current video frame straight into the screenshot editor for annotation or OCR.',
            'Export GIF: Convert the full clip or selected range into an animated GIF with configurable FPS and max width.',
          ],
        ),
      ],
    ),
    // Gene - Dec, 20, 2026: add floating screen pinning manual topic
    ManualTopic(
      id: 'screen_pinning',
      title: 'Floating Screen Pins',
      subtitle: 'Keep screenshots floating above other apps as a reference',
      icon: Icons.push_pin_rounded,
      keywords: [
        'pin',
        'pinned',
        'float',
        'floating',
        'always on top',
        'reference',
        'opacity',
        'transparent',
        'stick',
      ],
      sections: [
        ManualSection(
          title: 'Pinning a Capture to the Screen',
          description:
              'Float any still capture or annotated image in a borderless always-on-top window on macOS and Windows. Screen pinning is not yet available on Linux.',
          steps: [
            'Open a capture in the editor and click Pin in the top header bar, or press Cmd+Shift+T (macOS) / Ctrl+Shift+T (Windows).',
            'Drag anywhere on the pinned image to reposition it, or drag its edges to resize while keeping the aspect ratio.',
            'Press Escape, double-click the image, or use the close button to dismiss the pin.',
          ],
          shortcuts: ['Cmd+Shift+T'],
        ),
        ManualSection(
          title: 'Controls & Context Menu',
          description:
              'Adjust opacity or manage open pins without leaving the app you are working in:',
          steps: [
            'macOS: Hover over a pin to reveal the opacity slider, Copy Image button, and Close button. Right-click for opacity presets, Reset Size, Copy Image, Always on Top, Close Pin, and Close All Pins.',
            'Windows: Hover to reveal the close chip, hold Shift and scroll to change opacity, or hold Ctrl and scroll to zoom. Right-click for opacity presets, Reset Size, Always on Top, Close Pin, and Close All Pins.',
          ],
        ),
      ],
    ),
    ManualTopic(
      id: 'shortcuts_guide',
      title: 'Keyboard Shortcuts',
      subtitle: 'Global capture hotkeys and canvas editing shortcuts',
      icon: Icons.keyboard_rounded,
      badge: 'Cheat Sheet',
      keywords: [
        'shortcuts',
        'hotkeys',
        'keybindings',
        'commands',
        'undo',
        'redo',
        'copy',
        'paste',
        'save',
      ],
      sections: [
        ManualSection(
          title: 'Global Capture Hotkeys',
          description:
              'Trigger captures or recordings system-wide even while working in another app. On Windows and Linux, Cmd corresponds to Ctrl.',
          steps: [
            'Area Snip: Ctrl + Shift + X',
            'Full Screen Snip: Cmd + Shift + 2 (macOS) / Ctrl + Shift + 2 (Windows)',
            '3s Timer Snip: Cmd + Shift + 6 (macOS) / Ctrl + Shift + 6 (Windows)',
            'Panoramic Scrolling Capture: Cmd + Shift + P (macOS) / Ctrl + Shift + P (Windows)',
            'Record Area Video: Cmd + Shift + R (macOS) / Ctrl + Shift + R (Windows)',
            'Record Full Screen Video: Cmd + Shift + 7 (macOS) / Ctrl + Shift + 7 (Windows)',
          ],
          shortcuts: [
            'Ctrl+Shift+X',
            'Cmd+Shift+2',
            'Cmd+Shift+6',
            'Cmd+Shift+P',
            'Cmd+Shift+R',
            'Cmd+Shift+7',
          ],
        ),
        ManualSection(
          title: 'Canvas Editing & History',
          description:
              'Common shortcuts for editing, clipboard, and export (Cmd maps to Ctrl on Windows and Linux):',
          steps: [
            'Open Image File: Cmd + O / Ctrl + O',
            'Paste from Clipboard: Cmd + V / Ctrl + V',
            'Undo Last Action: Cmd + Z / Ctrl + Z',
            'Redo Last Action: Cmd + Shift + Z / Ctrl + Shift + Z',
            'Copy to Clipboard: Cmd + C / Ctrl + C',
            'Save As (PNG / JPEG / PDF): Cmd + S / Ctrl + S',
            'Toggle Screenshots Tray: Cmd + H / Ctrl + H',
            'Flatten Annotations into Bitmap: Cmd + Shift + F / Ctrl + Shift + F',
            'Clear All Annotations: Cmd + Shift + K / Ctrl + Shift + K',
            // Gene - Dec, 20, 2026: list Pin to Screen default shortcut
            'Pin to Screen: Cmd + Shift + T / Ctrl + Shift + T',
            'User Guide & Help: F1 or Cmd + ?',
          ],
          shortcuts: [
            'Cmd+O',
            'Cmd+V',
            'Cmd+Z',
            'Cmd+Shift+Z',
            'Cmd+C',
            'Cmd+S',
            'Cmd+H',
            'Cmd+Shift+F',
            'Cmd+Shift+K',
            'Cmd+Shift+T',
            'F1',
          ],
        ),
        ManualSection(
          title: 'Customizing Your Shortcuts',
          description:
              'Open Keyboard Shortcuts from the top overflow menu to assign custom key chords. Custom shortcuts are backed up in both SQLite and app preferences.',
        ),
      ],
    ),
    ManualTopic(
      id: 'troubleshooting',
      title: 'Permissions & System Setup',
      subtitle: 'macOS permissions, Windows tray, local storage, and updates',
      icon: Icons.settings_suggest_rounded,
      keywords: [
        'permissions',
        'macos',
        'accessibility',
        'screen recording',
        'windows',
        'tray',
        'logs',
        'crash',
        'sqlite',
        'database',
        'updates',
        'troubleshooting',
      ],
      sections: [
        ManualSection(
          title: 'macOS Screen Recording Permissions',
          description:
              'macOS requires explicit permission to capture screen pixels. If captures look blank or show only your wallpaper:',
          steps: [
            'If SnipSnap is already listed and toggled on in System Settings > Privacy & Security > Screen Recording, click Reset & Reopen in the SnipSnap permission dialog (or run: tccutil reset ScreenCapture dev.genexis.snipsnap in Terminal after quitting SnipSnap).',
            'Otherwise, open macOS System Settings > Privacy & Security > Screen Recording.',
            'Enable the toggle next to SnipSnap when prompted.',
            'Quit and reopen SnipSnap (Cmd + Q). macOS only applies the grant to a fresh app process.',
          ],
          tip:
              'Official Developer ID signed releases keep your Screen Recording grant across future updates. You only need to reset once if upgrading from an older unsigned build or switching from a local debug build.',
        ),
        ManualSection(
          title: 'macOS Accessibility Permissions',
          description:
              'To keep global capture hotkeys working while other apps are focused, enable SnipSnap under System Settings > Privacy & Security > Accessibility.',
        ),
        // Gene - Dec, 20, 2026: note macOS persistent menu bar alongside Windows system tray
        // ManualSection(
        //   title: 'Windows Tray & Crash Logs',
        //   description:
        //       'On Windows, SnipSnap keeps a system tray icon with a close-to-tray option so global hotkeys stay ready. If you hit an error or crash, open About SnipSnap from the overflow menu to open the local logs folder.',
        // ),
        ManualSection(
          title: 'Menu Bar, System Tray & Crash Logs',
          description:
              'On macOS, SnipSnap keeps a persistent menu bar icon with Keep in Menu Bar on Close so global hotkeys stay ready after closing the window. On Windows, the system tray icon offers Keep in Tray on Close. If you hit an error or crash, open About SnipSnap from the overflow menu to open the local logs folder.',
        ),
        ManualSection(
          title: 'Local SQLite Library',
          description:
              'Captures, vector annotations, and preferences stay locally on your computer in a SQLite database managed by Drift. The bottom tray shows the last 7 days, and older captures remain accessible in the Archive browser. No screenshots or OCR text leave your machine.',
          tags: ['Privacy First', '100% Local'],
        ),
        ManualSection(
          title: 'Software Updates',
          description:
              'Direct downloads check GitHub Releases automatically and can also be checked manually from the header bar or About dialog. Microsoft Store builds receive updates through the Microsoft Store.',
        ),
      ],
    ),
  ];
}
