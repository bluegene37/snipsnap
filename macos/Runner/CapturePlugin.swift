import AppKit
// Gene - Nov, 08, 2026: Added AVFoundation and CoreMedia imports for native H.264 MP4 screen & area recording, frame extraction, and video trimming.
// Gene - Nov, 13, 2026: Added ScreenCaptureKit, ImageIO, and UniformTypeIdentifiers for 60fps system-audio screen recording and GIF export.
import AVFoundation
// Gene - Dec, 26, 2026: import Carbon.HIToolbox for IsSecureEventInputEnabled and virtual key codes
import Carbon.HIToolbox
import CoreAudio
import CoreGraphics
import CoreMedia
import CoreVideo
import FlutterMacOS
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

// Gene - Nov, 13, 2026: Shared configuration passed into/out of the Snagit interactive pre-recording overlay.
struct OverlayRecordOptions {
  var fps: Int = 60
  var recordMic: Bool = false
  var micDeviceId: String? = nil
  var recordSystemAudio: Bool = true
  var recordCursor: Bool = true
  var highlightClicks: Bool = true
  var isFullScreen: Bool = false
}

// Gene - Nov, 13, 2026: Lightweight @unchecked Sendable wrapper for non-Sendable AVAssetExportSession across completion closures.
private struct UncheckedSendableBox<T>: @unchecked Sendable {
  let value: T
}

// Gene - Dec, 26, 2026: weak @unchecked Sendable wrapper for CapturePlugin callbacks
private final class WeakSendableBox<T: AnyObject>: @unchecked Sendable {
  weak var value: T?
  init(_ value: T) {
    self.value = value
  }
}

/// Native macOS Screen Capture Plugin.
/// Provides interactive screen capture overlay where:
/// - Clicking once (without drag) captures the whole screen.
/// - Clicking and dragging captures the selected rectangular area.
/// - Pressing any key escapes and cancels capture (no screenshot taken).
class CapturePlugin: NSObject {
  // Gene - Oct, 27, 2026: Retain FlutterMethodChannel reference and scrolling HUD windows on CapturePlugin instance.
  // Gene - Nov, 13, 2026: Retain FlutterTextureRegistry, sharedInstance guard for window hiding, countdown/click-highlight windows, menu-bar status item, and video players.
  private static weak var sharedInstance: CapturePlugin?

  // Gene - Nov, 13, 2026: Include in-flight stoppingSession in active capture guard so finalization cannot overlap a new session.
  // Old implementation:
  // static var isCaptureOrRecordingActive: Bool {
  //   guard let inst = sharedInstance else { return false }
  //   return !inst.activeWindows.isEmpty ||
  //     inst.countdownWindow != nil ||
  //     inst.recordingSession != nil ||
  //     inst.isMainWindowHiddenForCapture
  // }
  // Gene - Nov, 20, 2026: Include active Rust/ScreenCaptureKit scrollingEngine in isCaptureOrRecordingActive.
  // Old implementation:
  // static var isCaptureOrRecordingActive: Bool {
  //   guard let inst = sharedInstance else { return false }
  //   return !inst.activeWindows.isEmpty ||
  //     inst.countdownWindow != nil ||
  //     inst.recordingSession != nil ||
  //     inst.stoppingSession != nil ||
  //     inst.isMainWindowHiddenForCapture
  // }
  // Gene - Dec, 20, 2026: keep app alive when close-to-menu-bar is enabled and user has not quit
  private static let closeToTrayDefaultsKey = "snipsnap.closeToTray"

  static var isCaptureOrRecordingActive: Bool {
    guard let inst = sharedInstance else { return false }
    return !inst.activeWindows.isEmpty ||
      inst.countdownWindow != nil ||
      inst.recordingSession != nil ||
      inst.stoppingSession != nil ||
      inst.scrollingEngine != nil ||
      inst.isMainWindowHiddenForCapture
  }

  static var shouldHideOnClose: Bool {
    guard let inst = sharedInstance else { return false }
    return inst.closeToTrayEnabled && !inst.isForceQuitting && inst.trayStatusItem != nil
  }

  static var shouldKeepAliveWithoutWindows: Bool {
    guard let inst = sharedInstance else { return false }
    if inst.isForceQuitting { return false }
    // Gene - Dec, 20, 2026: keep app alive while floating pin panels are open
    // Gene - Dec, 26, 2026: also keep app alive while quick-access cards are on screen
    // return isCaptureOrRecordingActive || (inst.closeToTrayEnabled && inst.trayStatusItem != nil)
    // return isCaptureOrRecordingActive || !inst.pinnedPanels.isEmpty || (inst.closeToTrayEnabled && inst.trayStatusItem != nil)
    return isCaptureOrRecordingActive || !inst.pinnedPanels.isEmpty || !inst.quickAccessController.isEmpty || (inst.closeToTrayEnabled && inst.trayStatusItem != nil)
  }

  static func attachMainWindow(_ window: NSWindow) {
    let apply = {
      guard let inst = sharedInstance else { return }
      inst.mainWindow = window
      inst.installPersistentMenuBarItem()
    }
    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }

  static func hideMainWindowToMenuBar(_ window: NSWindow) {
    sharedInstance?.mainWindow = window
    window.orderOut(nil)
  }

  static func showMainWindow() {
    let apply = {
      let mainWin = sharedInstance?.resolveMainWindow()
      mainWin?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }

  static func prepareForTermination() {
    guard let inst = sharedInstance else { return }
    inst.isForceQuitting = true
    // Gene - Dec, 26, 2026: cancel any active studio export on quit
    inst.studioExporter?.cancel()
    inst.studioExporter = nil
    // Gene - Dec, 26, 2026: close webcam preview panel and stop camera session on quit
    inst.closeWebcamPreviewPanelInternal()
    inst.webcamRecorder?.stop(cancel: true) { _ in }
    inst.webcamRecorder = nil
    // Gene - Dec, 20, 2026: close floating pin panels on quit without firing removal callbacks
    // Gene - Dec, 26, 2026: dismiss quick-access floating cards on quit
    inst.quickAccessController.dismissAll(notifyDart: false)
    let panels = Array(inst.pinnedPanels.values)
    inst.pinnedPanels.removeAll()
    for panel in panels {
      panel.closeWithoutCallback()
    }
    if let item = inst.trayStatusItem {
      NSStatusBar.system.removeStatusItem(item)
      inst.trayStatusItem = nil
    }
    if let item = inst.recordingStatusItem {
      NSStatusBar.system.removeStatusItem(item)
      inst.recordingStatusItem = nil
    }
  }

  override init() {
    if UserDefaults.standard.object(forKey: Self.closeToTrayDefaultsKey) != nil {
      self.closeToTrayEnabled = UserDefaults.standard.bool(forKey: Self.closeToTrayDefaultsKey)
    } else {
      self.closeToTrayEnabled = true
    }
    super.init()
  }

  // Gene - Dec, 26, 2026: clear floating quick-access overlays and cancel studio export if plugin is deallocated
  deinit {
    studioExporter?.cancel()
    studioExporter = nil
    // Gene - Dec, 26, 2026: release webcam preview panel and camera session if plugin is torn down
    // closeWebcamPreviewPanelInternal()
    // Gene - Dec, 26, 2026: capture panel before main-thread dispatch since weak self is nil in deinit
    let panel = webcamPreviewPanel
    webcamPreviewPanel = nil
    if let panel {
      if Thread.isMainThread {
        panel.closeAndDetach()
      } else {
        DispatchQueue.main.async { panel.closeAndDetach() }
      }
    }
    webcamRecorder?.stop(cancel: true) { _ in }
    webcamRecorder = nil
    quickAccessController.dismissAll(notifyDart: false)
  }

  private var scrollingEngine: ScrollingCaptureEngine?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "snipsnap/capture",
      binaryMessenger: registrar.messenger
    )
    let instance = CapturePlugin()
    instance.channel = channel
    instance.textureRegistry = registrar.textures
    sharedInstance = instance
    channel.setMethodCallHandler { call, result in
      instance.handle(call, result: result)
    }
    // Gene - Dec, 20, 2026: mount persistent menu bar status item at launch
    if Thread.isMainThread {
      instance.installPersistentMenuBarItem()
    } else {
      DispatchQueue.main.async {
        instance.installPersistentMenuBarItem()
      }
    }
  }

  private var channel: FlutterMethodChannel?
  private var textureRegistry: FlutterTextureRegistry?
  private var activeWindows: [CaptureOverlayWindow] = []
  private var localKeyMonitor: Any?
  private var globalKeyMonitor: Any?
  private var activeResult: FlutterResult?
  // Gene - Nov, 20, 2026: Track async ScreenCaptureKit interactive overlay pre-capture generation so stale completions never present outdated panels.
  private var interactiveCaptureGeneration: Int = 0
  // Gene - Dec, 01, 2026: Thread-safe cache of verified ScreenCaptureKit authorization plus silent non-prompting probe helpers.
  private let liveCaptureStateLock = NSLock()
  private var _liveScreenCaptureVerified: Bool = false

  private var liveScreenCaptureVerified: Bool {
    get {
      liveCaptureStateLock.lock()
      defer { liveCaptureStateLock.unlock() }
      return _liveScreenCaptureVerified
    }
    set {
      liveCaptureStateLock.lock()
      _liveScreenCaptureVerified = newValue
      liveCaptureStateLock.unlock()
    }
  }

  private static let ignoredWindowProbeOwners: Set<String> = [
    "Window Server",
    "Dock",
    "SystemUIServer",
    "Control Center",
    "Notification Center",
    "Wallpaper",
  ]

  private static func hasLiveWindowTitleCaptureAccess() -> Bool {
    guard
      let windowList = CGWindowListCopyWindowInfo(
        [.optionOnScreenOnly, .excludeDesktopElements],
        kCGNullWindowID
      ) as? [[String: Any]]
    else {
      return false
    }
    let selfPid = ProcessInfo.processInfo.processIdentifier
    for info in windowList {
      let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? -1
      if layer != 0 { continue }
      let ownerPid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0
      if ownerPid == 0 || ownerPid == selfPid { continue }
      let ownerName = (info[kCGWindowOwnerName as String] as? String) ?? ""
      if ignoredWindowProbeOwners.contains(ownerName) { continue }
      if let title = (info[kCGWindowName as String] as? String)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
        !title.isEmpty
      {
        return true
      }
    }
    return false
  }

  private static func isScreenCaptureUserDeclinedError(_ error: Error?) -> Bool {
    guard let error = error else { return false }
    if #available(macOS 13.0, *),
       let scError = error as? SCStreamError,
       scError.code == .userDeclined
    {
      return true
    }
    return (error as NSError).code == -3801
  }

  private func relaunchApplication(
    resetScreenCaptureTcc: Bool,
    result: @escaping FlutterResult
  ) {
    let bundlePath = Bundle.main.bundlePath
    let bundleId = Bundle.main.bundleIdentifier ?? ""
    let pid = ProcessInfo.processInfo.processIdentifier
    guard !bundleId.isEmpty, bundlePath.hasSuffix(".app") else {
      result(false)
      return
    }
    let helperScript = """
    PID="$1"; BUNDLE_ID="$2"; APP="$3"; RESET_TCC="$4"
    TRIES=0
    while /bin/kill -0 "$PID" 2>/dev/null; do
      /bin/sleep 0.1
      TRIES=$((TRIES + 1))
      if [ "$TRIES" -ge 50 ]; then break; fi
    done
    if [ "$RESET_TCC" = "1" ]; then
      /usr/bin/tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
    fi
    /usr/bin/open "$APP"
    """
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [
      "-c",
      helperScript,
      "snipsnap-relaunch",
      "\(pid)",
      bundleId,
      bundlePath,
      resetScreenCaptureTcc ? "1" : "0",
    ]
    do {
      try process.run()
      result(true)
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
        NSApp.terminate(nil)
      }
    } catch {
      result(false)
    }
  }

  private var scrollingGuideWindow: NSPanel?
  private var scrollingHudWindow: NSPanel?
  private var scrollingKeyMonitor: Any?
  private var scrollingLocalKeyMonitor: Any?

  // Gene - Nov, 08, 2026: Added screen recording session state and floating recording HUD windows.
  // Gene - Nov, 13, 2026: Added main-window hide guard, lastHiddenMainWindowScreen tracker, 3-2-1 countdown window, click-highlight window, menu-bar stop item, and native FlutterTexture video players.
  private var isMainWindowHiddenForCapture: Bool = false
  private weak var lastHiddenMainWindowScreen: NSScreen?
  private var countdownWindow: CountdownOverlayWindow?
  private var countdownTimer: DispatchSourceTimer?
  private var countdownEscapeLocalMonitor: Any?
  private var countdownEscapeGlobalMonitor: Any?
  private var clickHighlightWindow: ClickHighlightOverlayWindow?
  private var recordingGuideWindow: NSPanel?
  private var recordingHudWindow: NSPanel?
  private var recordingStatusItem: NSStatusItem?
  // Gene - Dec, 20, 2026: persistent menu bar item state so macOS stays accessible after closing the window
  private weak var mainWindow: NSWindow?
  private var trayStatusItem: NSStatusItem?
  private var trayMenu: NSMenu?
  private var keepInMenuBarItem: NSMenuItem?
  private var isRecordingStatusActive: Bool = false
  private var closeToTrayEnabled: Bool = true
  private var isForceQuitting: Bool = false
  private var recordingSession: MacScreenRecordingSession?
  // Gene - Nov, 13, 2026: Retain session strongly in stoppingSession until AVAssetWriter.finishWriting completes.
  private var stoppingSession: MacScreenRecordingSession?
  // Gene - Dec, 26, 2026: track optional companion webcam recorder and floating preview panel
  private var webcamRecorder: MacWebcamRecorder?
  private var webcamPreviewPanel: WebcamPreviewPanel?
  // Gene - Dec, 26, 2026: track active studio exporter for cancellation and quit cleanup
  private var studioExporter: VideoStudioExporter?
  private var videoPlayers: [Int64: MacVideoTexturePlayer] = [:]
  // Gene - Dec, 20, 2026: active floating pin panels keyed by id
  private var pinnedPanels: [String: PinnedImagePanel] = [:]
  private var nextPinId: Int = 1
  // Gene - Dec, 26, 2026: keep-hidden flag for background interactive captures and quick-access card controller
  private var keepMainWindowHiddenForInteractiveCapture: Bool = false
  private lazy var quickAccessController: QuickAccessOverlayController = {
    let controller = QuickAccessOverlayController()
    controller.onAction = { [weak self] id, action in
      let send: () -> Void = {
        self?.channel?.invokeMethod("onQuickAccessAction", arguments: [
          "id": id,
          "action": action,
        ])
      }
      if Thread.isMainThread {
        send()
      } else {
        DispatchQueue.main.async(execute: send)
      }
    }
    return controller
  }()

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "captureInteractive":
      // Gene - Nov, 08, 2026: Support optional initialMode ("capture" or "record") in captureInteractive.
      // Gene - Nov, 13, 2026: Pass Snagit initial recording options (fps, mic, micDeviceId, systemAudio, cursor, clicks) into overlay.
      // Gene - Dec, 26, 2026: read keepMainWindowHidden so background interactive snips do not flash the editor window
      guard
        let args = call.arguments as? [String: Any],
        let targetPath = args["targetPath"] as? String
      else {
        result(FlutterError(code: "bad_args", message: "targetPath missing", details: nil))
        return
      }
      let initialMode = (args["initialMode"] as? String) ?? "capture"
      let keepMainWindowHidden = (args["keepMainWindowHidden"] as? Bool) ?? false
      let initialOptions = OverlayRecordOptions(
        fps: (args["initialFps"] as? NSNumber)?.intValue ?? (args["initialFps"] as? Int) ?? 60,
        recordMic: (args["initialRecordMic"] as? Bool) ?? false,
        micDeviceId: args["initialMicDeviceId"] as? String,
        recordSystemAudio: (args["initialRecordSystemAudio"] as? Bool) ?? true,
        recordCursor: (args["initialRecordCursor"] as? Bool) ?? true,
        highlightClicks: (args["initialHighlightClicks"] as? Bool) ?? true,
        isFullScreen: false
      )
      // Old implementation:
      // startInteractiveCapture(
      //   targetPath: targetPath,
      //   initialMode: initialMode,
      //   initialRecordOptions: initialOptions,
      //   result: result
      // )
      startInteractiveCapture(
        targetPath: targetPath,
        initialMode: initialMode,
        initialRecordOptions: initialOptions,
        keepMainWindowHidden: keepMainWindowHidden,
        result: result
      )

    case "captureFullScreen":
      guard
        let args = call.arguments as? [String: Any],
        let targetPath = args["targetPath"] as? String
      else {
        result(FlutterError(code: "bad_args", message: "targetPath missing", details: nil))
        return
      }
      captureFullScreen(targetPath: targetPath, result: result)

    case "screenCaptureAuthorized":
      // Preflight only. It never prompts, so a granted app pays nothing and a
      // refused one gets a plain `false` the Dart side can act on.
      // Gene - Dec, 01, 2026: Combine CGPreflightScreenCaptureAccess with live ScreenCaptureKit/CGWindowList verification so already-granted/toggled permissions never falsely report denied.
      // Old implementation:
      // result(CGPreflightScreenCaptureAccess())
      result(
        CGPreflightScreenCaptureAccess() ||
          self.liveScreenCaptureVerified ||
          CapturePlugin.hasLiveWindowTitleCaptureAccess()
      )

    case "requestScreenCaptureAccess":
      // Gene - Dec, 01, 2026: Fast-path already-granted permissions and probe ScreenCaptureKit on macOS 14+ without stacking CGRequestScreenCaptureAccess popups.
      // Old implementation:
      // result(CGRequestScreenCaptureAccess())
      if CGPreflightScreenCaptureAccess() ||
        self.liveScreenCaptureVerified ||
        CapturePlugin.hasLiveWindowTitleCaptureAccess()
      {
        result(true)
        return
      }
      if #available(macOS 14.0, *) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) {
          [weak self] content, err in
          guard let self = self else {
            DispatchQueue.main.async { result(false) }
            return
          }
          let ok = (err == nil && content != nil && !(content!.displays.isEmpty))
          self.liveScreenCaptureVerified = ok
          DispatchQueue.main.async {
            result(ok)
          }
        }
      } else {
        result(CGRequestScreenCaptureAccess())
      }

    // Gene - Nov, 25, 2026: Reset stale macOS ScreenCapture TCC entry (e.g. after upgrading from an ad-hoc build to a Developer ID signed release) and relaunch the app cleanly.
    // Gene - Dec, 01, 2026: Share relaunch helper between resetScreenCapturePermissionAndRelaunch and non-destructive relaunchApp.
    // Old implementation:
    // case "resetScreenCapturePermissionAndRelaunch":
    //   let bundlePath = Bundle.main.bundlePath
    //   let bundleId = Bundle.main.bundleIdentifier ?? ""
    //   let pid = ProcessInfo.processInfo.processIdentifier
    //   guard !bundleId.isEmpty, bundlePath.hasSuffix(".app") else {
    //     result(false)
    //     return
    //   }
    //   let helperScript = """
    //   PID="$1"; BUNDLE_ID="$2"; APP="$3"
    //   TRIES=0
    //   while /bin/kill -0 "$PID" 2>/dev/null; do
    //     /bin/sleep 0.1
    //     TRIES=$((TRIES + 1))
    //     if [ "$TRIES" -ge 50 ]; then break; fi
    //   done
    //   /usr/bin/tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
    //   /usr/bin/open "$APP"
    //   """
    //   let process = Process()
    //   process.executableURL = URL(fileURLWithPath: "/bin/sh")
    //   process.arguments = ["-c", helperScript, "snipsnap-tcc-reset", "\(pid)", bundleId, bundlePath]
    //   do {
    //     try process.run()
    //     result(true)
    //     DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
    //       NSApp.terminate(nil)
    //     }
    //   } catch {
    //     result(false)
    //   }
    case "resetScreenCapturePermissionAndRelaunch":
      relaunchApplication(resetScreenCaptureTcc: true, result: result)

    case "relaunchApp":
      relaunchApplication(resetScreenCaptureTcc: false, result: result)

    // Gene - Nov, 03, 2026: Added accessibility checks and settings deep link for macOS global capture hotkeys.
    case "accessibilityAuthorized":
      result(AXIsProcessTrusted())

    case "requestAccessibilityAccess":
      let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
      let options = [promptKey: true] as CFDictionary
      result(AXIsProcessTrustedWithOptions(options))

    case "openAccessibilitySettings":
      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
        NSWorkspace.shared.open(url)
        result(true)
      } else {
        result(false)
      }

    // Gene - Dec, 01, 2026: Deep-link directly to Screen Recording privacy settings via channel before Process fallback.
    case "openScreenRecordingSettings":
      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
        NSWorkspace.shared.open(url)
        result(true)
      } else {
        result(false)
      }

    // Gene - Oct, 27, 2026: Added captureRect and simulateScroll for panoramic scrolling capture.
    // Gene - Oct, 27, 2026: Updated captureRect to convert Retina pixel coordinates to Quartz points using backingScaleFactor.
    case "captureRect":
      guard
        let args = call.arguments as? [String: Any],
        let xVal = (args["x"] as? NSNumber)?.doubleValue ?? (args["x"] as? Double),
        let yVal = (args["y"] as? NSNumber)?.doubleValue ?? (args["y"] as? Double),
        let wVal = (args["width"] as? NSNumber)?.doubleValue ?? (args["width"] as? Double),
        let hVal = (args["height"] as? NSNumber)?.doubleValue ?? (args["height"] as? Double)
      else {
        result(FlutterError(code: "bad_args", message: "rect parameters missing", details: nil))
        return
      }
      // Old implementation:
      // let rect = CGRect(x: CGFloat(xVal), y: CGFloat(yVal), width: CGFloat(wVal), height: CGFloat(hVal))
      // guard
      //   let image = CGWindowListCreateImage(rect, .optionOnScreenOnly, kCGNullWindowID, .bestResolution)
      // else {
      //   result(nil)
      //   return
      // }
      // Gene - Dec, 02, 2026: Resolve backingScaleFactor from the screen containing the target rect rather than always using NSScreen.screens.first (fixes mixed-DPI multi-monitor cropping).
      // Old implementation:
      // let scale = NSScreen.screens.first?.backingScaleFactor ?? 1.0
      // let pointRect = CGRect(
      //   x: CGFloat(xVal) / scale,
      //   y: CGFloat(yVal) / scale,
      //   width: CGFloat(wVal) / scale,
      //   height: CGFloat(hVal) / scale
      // )
      // Gene - Dec, 26, 2026: support logicalPoints Quartz coordinates and active display bounds check for repeat last region
      // Old implementation:
      // let primaryScale = NSScreen.screens.first?.backingScaleFactor ?? 1.0
      // let primaryHeight = NSScreen.screens.first?.frame.height ?? 0.0
      // let approxMidX = CGFloat(xVal + wVal * 0.5) / primaryScale
      // let approxMidY = primaryHeight - (CGFloat(yVal + hVal * 0.5) / primaryScale)
      // let matchedScreen = NSScreen.screens.first(where: {
      //   $0.frame.contains(NSPoint(x: approxMidX, y: approxMidY))
      // }) ?? NSScreen.screens.first
      // let scale = max(1.0, matchedScreen?.backingScaleFactor ?? 1.0)
      // let pointRect = CGRect(
      //   x: CGFloat(xVal) / scale,
      //   y: CGFloat(yVal) / scale,
      //   width: CGFloat(wVal) / scale,
      //   height: CGFloat(hVal) / scale
      // )
      let logicalPoints = (args["logicalPoints"] as? Bool) ?? false
      let pointRect: CGRect
      if logicalPoints {
        let candidate = CGRect(
          x: CGFloat(xVal),
          y: CGFloat(yVal),
          width: CGFloat(wVal),
          height: CGFloat(hVal)
        )
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0.0
        let onActiveDisplay = candidate.width >= 1 && candidate.height >= 1 && NSScreen.screens.contains { screen in
          let f = screen.frame
          let quartzScreen = CGRect(
            x: f.origin.x,
            y: primaryHeight - (f.origin.y + f.height),
            width: f.width,
            height: f.height
          )
          return quartzScreen.intersects(candidate)
        }
        guard onActiveDisplay else {
          result(nil)
          return
        }
        pointRect = candidate
      } else {
        let primaryScale = NSScreen.screens.first?.backingScaleFactor ?? 1.0
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0.0
        let approxMidX = CGFloat(xVal + wVal * 0.5) / primaryScale
        let approxMidY = primaryHeight - (CGFloat(yVal + hVal * 0.5) / primaryScale)
        let matchedScreen = NSScreen.screens.first(where: {
          $0.frame.contains(NSPoint(x: approxMidX, y: approxMidY))
        }) ?? NSScreen.screens.first
        let scale = max(1.0, matchedScreen?.backingScaleFactor ?? 1.0)
        pointRect = CGRect(
          x: CGFloat(xVal) / scale,
          y: CGFloat(yVal) / scale,
          width: CGFloat(wVal) / scale,
          height: CGFloat(hVal) / scale
        )
      }
      guard
        let image = CGWindowListCreateImage(pointRect, .optionOnScreenOnly, kCGNullWindowID, .bestResolution)
      else {
        result(nil)
        return
      }
      let rep = NSBitmapImageRep(cgImage: image)
      guard let data = rep.representation(using: .png, properties: [:]) else {
        result(nil)
        return
      }
      result(FlutterStandardTypedData(bytes: data))

    // Gene - Oct, 27, 2026: Added native floating HUD controls for panoramic scrolling capture.
    case "showScrollingHud":
      guard
        let args = call.arguments as? [String: Any],
        let xVal = (args["x"] as? NSNumber)?.doubleValue ?? (args["x"] as? Double),
        let yVal = (args["y"] as? NSNumber)?.doubleValue ?? (args["y"] as? Double),
        let wVal = (args["width"] as? NSNumber)?.doubleValue ?? (args["width"] as? Double),
        let hVal = (args["height"] as? NSNumber)?.doubleValue ?? (args["height"] as? Double)
      else {
        result(FlutterError(code: "bad_args", message: "rect parameters missing", details: nil))
        return
      }
      let rect = CGRect(x: CGFloat(xVal), y: CGFloat(yVal), width: CGFloat(wVal), height: CGFloat(hVal))
      showScrollingHud(for: rect)
      result(true)

    case "updateScrollingHud":
      guard
        let args = call.arguments as? [String: Any],
        let height = (args["height"] as? NSNumber)?.intValue ?? (args["height"] as? Int),
        let frameCount = (args["frameCount"] as? NSNumber)?.intValue ?? (args["frameCount"] as? Int)
      else {
        result(FlutterError(code: "bad_args", message: "stats parameters missing", details: nil))
        return
      }
      updateScrollingHud(height: height, frameCount: frameCount)
      result(true)

    case "closeScrollingHud":
      closeScrollingHud()
      result(true)

    case "simulateScroll":
      guard
        let args = call.arguments as? [String: Any],
        let deltaY = (args["deltaY"] as? NSNumber)?.int32Value ?? (args["deltaY"] as? Int32)
      else {
        result(nil)
        return
      }
      let scrollEvent = CGEvent(
        scrollWheelEvent2Source: nil,
        units: .pixel,
        wheelCount: 1,
        wheel1: deltaY,
        wheel2: 0,
        wheel3: 0
      )
      if let xVal = (args["x"] as? NSNumber)?.doubleValue ?? (args["x"] as? Double),
         let yVal = (args["y"] as? NSNumber)?.doubleValue ?? (args["y"] as? Double) {
        scrollEvent?.location = CGPoint(x: CGFloat(xVal), y: CGFloat(yVal))
      }
      scrollEvent?.post(tap: .cghidEventTap)
      result(true)

    // Gene - Nov, 20, 2026: Native ScreenCaptureKit + Rust snipsnap_core scrolling capture session controls.
    case "startScrollingCapture":
      guard
        let args = call.arguments as? [String: Any],
        let xVal = (args["x"] as? NSNumber)?.doubleValue ?? (args["x"] as? Double),
        let yVal = (args["y"] as? NSNumber)?.doubleValue ?? (args["y"] as? Double),
        let wVal = (args["width"] as? NSNumber)?.doubleValue ?? (args["width"] as? Double),
        let hVal = (args["height"] as? NSNumber)?.doubleValue ?? (args["height"] as? Double),
        let targetPath = args["targetPath"] as? String
      else {
        result(FlutterError(code: "bad_args", message: "scrolling capture arguments missing", details: nil))
        return
      }
      let maxDimension = (args["maxDimension"] as? NSNumber)?.intValue ?? (args["maxDimension"] as? Int) ?? 16000
      let axisMode = (args["axisMode"] as? NSNumber)?.intValue ?? (args["axisMode"] as? Int) ?? 0
      let rect = CGRect(x: CGFloat(xVal), y: CGFloat(yVal), width: CGFloat(wVal), height: CGFloat(hVal))
      startNativeScrollingCapture(
        quartzRect: rect,
        targetPath: targetPath,
        maxDimension: maxDimension,
        axisMode: axisMode,
        result: result
      )

    case "setScrollingAutoMode":
      let enabled = ((call.arguments as? [String: Any])?["enabled"] as? Bool) ?? false
      scrollingEngine?.setAutoScroll(enabled)
      result(true)

    case "pauseScrollingCapture":
      scrollingEngine?.pause()
      result(true)

    case "resumeScrollingCapture":
      scrollingEngine?.resume()
      result(true)

    case "finishScrollingCapture":
      scrollingEngine?.finish()
      result(true)

    case "cancelScrollingCapture":
      scrollingEngine?.cancel()
      result(true)

    // Gene - Nov, 20, 2026: Off-main-thread native ImageIO codecs for RGBA->PNG and RGBA->JPEG used after fast Rust FFI pixel edits.
    case "saveRgbaToPng":
      guard
        let args = call.arguments as? [String: Any],
        let typed = args["bytes"] as? FlutterStandardTypedData,
        let width = (args["width"] as? NSNumber)?.intValue ?? (args["width"] as? Int),
        let height = (args["height"] as? NSNumber)?.intValue ?? (args["height"] as? Int),
        let targetPath = args["targetPath"] as? String,
        width > 0, height > 0, typed.data.count >= width * height * 4
      else {
        result(false)
        return
      }
      let pngData = typed.data
      DispatchQueue.global(qos: .userInitiated).async {
        let ok = autoreleasepool { () -> Bool in
          guard let provider = CGDataProvider(data: pngData as CFData) else { return false }
          let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.last.rawValue
          guard let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
          ) else { return false }
          let url = URL(fileURLWithPath: targetPath)
          guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
          ) else { return false }
          CGImageDestinationAddImage(dest, cgImage, nil)
          return CGImageDestinationFinalize(dest)
        }
        DispatchQueue.main.async {
          result(ok)
        }
      }

    case "encodeRgbaToJpg":
      guard
        let args = call.arguments as? [String: Any],
        let typed = args["bytes"] as? FlutterStandardTypedData,
        let width = (args["width"] as? NSNumber)?.intValue ?? (args["width"] as? Int),
        let height = (args["height"] as? NSNumber)?.intValue ?? (args["height"] as? Int),
        width > 0, height > 0, typed.data.count >= width * height * 4
      else {
        result(nil)
        return
      }
      let qualityInt = (args["quality"] as? NSNumber)?.intValue ?? (args["quality"] as? Int) ?? 90
      let q = max(0.1, min(1.0, Double(qualityInt) / 100.0))
      let jpgSource = typed.data
      DispatchQueue.global(qos: .userInitiated).async {
        let outData: Data? = autoreleasepool {
          // Gene - Nov, 22, 2026: Composite semi-transparent/erased straight-RGBA pixels over white before JPEG encoding so transparent regions never export as black.
          // Old implementation:
          // guard let provider = CGDataProvider(data: jpgSource as CFData) else { return nil }
          let byteCount = width * height * 4
          let hasAlpha = jpgSource.withUnsafeBytes { raw -> Bool in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return false }
            var i = 3
            while i < byteCount {
              if ptr[i] < 255 { return true }
              i += 4
            }
            return false
          }
          let rgbData: Data
          if hasAlpha {
            var composited = [UInt8](jpgSource)
            var idx = 0
            while idx + 3 < byteCount {
              let a = Int(composited[idx + 3])
              if a == 0 {
                composited[idx] = 255
                composited[idx + 1] = 255
                composited[idx + 2] = 255
                composited[idx + 3] = 255
              } else if a < 255 {
                let inv = 255 - a
                composited[idx] = UInt8((Int(composited[idx]) * a + 255 * inv + 127) / 255)
                composited[idx + 1] = UInt8((Int(composited[idx + 1]) * a + 255 * inv + 127) / 255)
                composited[idx + 2] = UInt8((Int(composited[idx + 2]) * a + 255 * inv + 127) / 255)
                composited[idx + 3] = 255
              }
              idx += 4
            }
            rgbData = Data(composited)
          } else {
            rgbData = jpgSource
          }
          guard let provider = CGDataProvider(data: rgbData as CFData) else { return nil }
          let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.noneSkipLast.rawValue
          guard let cgImage = CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
          ) else { return nil }
          let mutable = NSMutableData()
          guard let dest = CGImageDestinationCreateWithData(
            mutable as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
          ) else { return nil }
          let props: CFDictionary = [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary
          CGImageDestinationAddImage(dest, cgImage, props)
          guard CGImageDestinationFinalize(dest) else { return nil }
          return mutable as Data
        }
        DispatchQueue.main.async {
          if let outData = outData {
            result(FlutterStandardTypedData(bytes: outData))
          } else {
            result(nil)
          }
        }
      }

    // Gene - Nov, 08, 2026: Added native NSPasteboard clipboard operations (eliminating osascript subprocess overhead) and native screen recording / video frame / trim methods.
    case "copyImageToClipboard":
      guard let args = call.arguments as? [String: Any] else {
        result(false)
        return
      }
      if let typedBytes = args["bytes"] as? FlutterStandardTypedData {
        let pb = NSPasteboard.general
        pb.clearContents()
        let ok = pb.setData(typedBytes.data, forType: .png)
        result(ok)
        return
      }
      if let filePath = args["filePath"] as? String,
         let data = try? Data(contentsOf: URL(fileURLWithPath: filePath)) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let ok = pb.setData(data, forType: .png)
        result(ok)
        return
      }
      result(false)

    case "pasteImageFromClipboard":
      guard
        let args = call.arguments as? [String: Any],
        let targetPath = args["targetPath"] as? String
      else {
        result(nil)
        return
      }
      let pb = NSPasteboard.general
      if let pngData = pb.data(forType: .png) {
        do {
          try pngData.write(to: URL(fileURLWithPath: targetPath), options: .atomic)
          result(targetPath)
          return
        } catch {}
      }
      // Gene - Dec, 8, 2026: read copied Finder image files directly before NSImage(pasteboard:) falls back to a file icon
      // Old implementation:
      // if let img = NSImage(pasteboard: pb),
      //    let tiffData = img.tiffRepresentation,
      //    let rep = NSBitmapImageRep(data: tiffData),
      //    let pngData = rep.representation(using: .png, properties: [:]) {
      //   do {
      //     try pngData.write(to: URL(fileURLWithPath: targetPath), options: .atomic)
      //     result(targetPath)
      //     return
      //   } catch {}
      // }
      if let urls = pb.readObjects(
        forClasses: [NSURL.self],
        options: [.urlReadingFileURLsOnly: true]
      ) as? [URL] {
        let imageExtensions: Set<String> = [
          "png", "jpg", "jpeg", "webp", "gif", "heic", "bmp", "tiff", "tif"
        ]
        for url in urls where url.isFileURL {
          let ext = url.pathExtension.lowercased()
          guard imageExtensions.contains(ext),
                FileManager.default.fileExists(atPath: url.path) else {
            continue
          }
          if ext == "png", let rawData = try? Data(contentsOf: url) {
            do {
              try rawData.write(to: URL(fileURLWithPath: targetPath), options: .atomic)
              result(targetPath)
              return
            } catch {}
          }
          if let fileImg = NSImage(contentsOf: url),
             let tiffData = fileImg.tiffRepresentation,
             let rep = NSBitmapImageRep(data: tiffData),
             let pngData = rep.representation(using: .png, properties: [:]) {
            do {
              try pngData.write(to: URL(fileURLWithPath: targetPath), options: .atomic)
              result(targetPath)
              return
            } catch {}
          }
        }
      }
      if let img = NSImage(pasteboard: pb),
         let tiffData = img.tiffRepresentation,
         let rep = NSBitmapImageRep(data: tiffData),
         let pngData = rep.representation(using: .png, properties: [:]) {
        do {
          try pngData.write(to: URL(fileURLWithPath: targetPath), options: .atomic)
          result(targetPath)
          return
        } catch {}
      }
      result(nil)

    case "copyFileToClipboard":
      guard
        let args = call.arguments as? [String: Any],
        let filePath = args["filePath"] as? String
      else {
        result(false)
        return
      }
      let url = URL(fileURLWithPath: filePath) as NSURL
      let pb = NSPasteboard.general
      pb.clearContents()
      let ok = pb.writeObjects([url])
      result(ok)

    // Gene - Nov, 13, 2026: Added main-window visibility, audio device enumeration, microphone permission/mute, extended SCStream recording params, cutVideo, exportVideoAsGif, and FlutterTexture video player handlers.
    // Old implementation:
    // case "startScreenRecording":
    //   guard
    //     let args = call.arguments as? [String: Any],
    //     let targetPath = args["targetPath"] as? String
    //   else {
    //     result(FlutterError(code: "bad_args", message: "targetPath missing", details: nil))
    //     return
    //   }
    //   let thumbnailPath = (args["thumbnailPath"] as? String) ?? ""
    //   let fullScreen = (args["fullScreen"] as? Bool) ?? false
    //   let xVal = (args["x"] as? NSNumber)?.doubleValue ?? (args["x"] as? Double) ?? 0.0
    //   let yVal = (args["y"] as? NSNumber)?.doubleValue ?? (args["y"] as? Double) ?? 0.0
    //   let wVal = (args["width"] as? NSNumber)?.doubleValue ?? (args["width"] as? Double) ?? 0.0
    //   let hVal = (args["height"] as? NSNumber)?.doubleValue ?? (args["height"] as? Double) ?? 0.0
    //   let fps = (args["fps"] as? NSNumber)?.intValue ?? (args["fps"] as? Int) ?? 30
    //   let recordAudio = (args["recordAudio"] as? Bool) ?? false
    //
    //   startNativeScreenRecording(
    //     targetPath: targetPath,
    //     thumbnailPath: thumbnailPath,
    //     fullScreen: fullScreen,
    //     rect: CGRect(x: xVal, y: yVal, width: wVal, height: hVal),
    //     fps: fps,
    //     recordAudio: recordAudio,
    //     result: result
    //   )
    case "setMainWindowVisible":
      let visible = ((call.arguments as? [String: Any])?["visible"] as? Bool) ?? true
      DispatchQueue.main.async { [weak self] in
        guard let self = self else {
          result(nil)
          return
        }
        // Gene - Dec, 20, 2026: use resolveMainWindow so NSStatusBarWindow is never treated as the main window
        // let mainWin = NSApp.windows.first(where: { !($0 is NSPanel) }) ?? NSApp.windows.first
        let mainWin = self.resolveMainWindow()
        // Gene - Nov, 13, 2026: Capture the main window's NSScreen before ordering it out so fallback full-screen recording honors the monitor where SnipSnap was open.
        // Old implementation:
        // if visible {
        //   self.isMainWindowHiddenForCapture = false
        //   mainWin?.makeKeyAndOrderFront(nil)
        //   NSApp.activate(ignoringOtherApps: true)
        // } else {
        //   self.isMainWindowHiddenForCapture = true
        //   mainWin?.orderOut(nil)
        // }
        if visible {
          self.isMainWindowHiddenForCapture = false
          self.lastHiddenMainWindowScreen = nil
          mainWin?.makeKeyAndOrderFront(nil)
          NSApp.activate(ignoringOtherApps: true)
        } else {
          self.lastHiddenMainWindowScreen = mainWin?.screen
          self.isMainWindowHiddenForCapture = true
          mainWin?.orderOut(nil)
        }
        result(nil)
      }

    case "listAudioInputDevices":
      let devices = CapturePlugin.enumerateAudioInputDevices()
      result(devices)

    case "microphoneAuthorized":
      result(AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)

    case "requestMicrophoneAccess":
      AVCaptureDevice.requestAccess(for: .audio) { granted in
        DispatchQueue.main.async {
          result(granted)
        }
      }

    // Gene - Dec, 26, 2026: add camera device listing and video permission handlers
    case "listVideoInputDevices":
      let devices = CapturePlugin.enumerateVideoInputDevices()
      result(devices)

    case "cameraAuthorized":
      result(AVCaptureDevice.authorizationStatus(for: .video) == .authorized)

    case "requestCameraAccess":
      let status = AVCaptureDevice.authorizationStatus(for: .video)
      if status == .authorized {
        result(true)
      } else if status == .notDetermined {
        AVCaptureDevice.requestAccess(for: .video) { granted in
          DispatchQueue.main.async {
            result(granted)
          }
        }
      } else {
        result(false)
      }

    case "setRecordingMicrophoneMuted":
      let muted = ((call.arguments as? [String: Any])?["muted"] as? Bool) ?? false
      recordingSession?.setMicrophoneMuted(muted)
      updateRecordingHudState()
      result(true)

    case "startScreenRecording":
      guard
        let args = call.arguments as? [String: Any],
        let targetPath = args["targetPath"] as? String
      else {
        result(FlutterError(code: "bad_args", message: "targetPath missing", details: nil))
        return
      }
      let thumbnailPath = (args["thumbnailPath"] as? String) ?? ""
      let fullScreen = (args["fullScreen"] as? Bool) ?? false
      let xVal = (args["x"] as? NSNumber)?.doubleValue ?? (args["x"] as? Double) ?? 0.0
      let yVal = (args["y"] as? NSNumber)?.doubleValue ?? (args["y"] as? Double) ?? 0.0
      let wVal = (args["width"] as? NSNumber)?.doubleValue ?? (args["width"] as? Double) ?? 0.0
      let hVal = (args["height"] as? NSNumber)?.doubleValue ?? (args["height"] as? Double) ?? 0.0
      let fps = (args["fps"] as? NSNumber)?.intValue ?? (args["fps"] as? Int) ?? 60
      let recordAudio = (args["recordAudio"] as? Bool) ?? false
      let micDeviceId = args["microphoneDeviceId"] as? String
      let recordSystemAudio = (args["recordSystemAudio"] as? Bool) ?? true
      let recordCursor = (args["recordCursor"] as? Bool) ?? true
      let highlightClicks = (args["highlightClicks"] as? Bool) ?? true
      // Gene - Dec, 26, 2026: parse opt-in recordKeystrokes flag for studio keystroke capture
      let recordKeystrokes = (args["recordKeystrokes"] as? Bool) ?? false
      // Gene - Dec, 26, 2026: parse optional webcam recording settings
      let recordWebcam = (args["recordWebcam"] as? Bool) ?? false
      let webcamDeviceId = args["webcamDeviceId"] as? String
      let webcamTargetPath = args["webcamTargetPath"] as? String
      let webcamMirrored = (args["webcamMirrored"] as? Bool) ?? true
      let countdownSeconds = (args["countdownSeconds"] as? NSNumber)?.intValue ?? (args["countdownSeconds"] as? Int) ?? 0

      // Gene - Dec, 26, 2026: forward recordKeystrokes flag to startNativeScreenRecording
      // startNativeScreenRecording(
      //   targetPath: targetPath,
      //   thumbnailPath: thumbnailPath,
      //   fullScreen: fullScreen,
      //   rect: CGRect(x: xVal, y: yVal, width: wVal, height: hVal),
      //   fps: fps,
      //   recordAudio: recordAudio,
      //   microphoneDeviceId: micDeviceId,
      //   recordSystemAudio: recordSystemAudio,
      //   recordCursor: recordCursor,
      //   highlightClicks: highlightClicks,
      //   countdownSeconds: countdownSeconds,
      //   result: result
      // )
      // Gene - Dec, 26, 2026: pass optional webcam recording arguments to startNativeScreenRecording
      // startNativeScreenRecording(
      //   targetPath: targetPath,
      //   thumbnailPath: thumbnailPath,
      //   fullScreen: fullScreen,
      //   rect: CGRect(x: xVal, y: yVal, width: wVal, height: hVal),
      //   fps: fps,
      //   recordAudio: recordAudio,
      //   microphoneDeviceId: micDeviceId,
      //   recordSystemAudio: recordSystemAudio,
      //   recordCursor: recordCursor,
      //   highlightClicks: highlightClicks,
      //   recordKeystrokes: recordKeystrokes,
      //   countdownSeconds: countdownSeconds,
      //   result: result
      // )
      startNativeScreenRecording(
        targetPath: targetPath,
        thumbnailPath: thumbnailPath,
        fullScreen: fullScreen,
        rect: CGRect(x: xVal, y: yVal, width: wVal, height: hVal),
        fps: fps,
        recordAudio: recordAudio,
        microphoneDeviceId: micDeviceId,
        recordSystemAudio: recordSystemAudio,
        recordCursor: recordCursor,
        highlightClicks: highlightClicks,
        recordKeystrokes: recordKeystrokes,
        recordWebcam: recordWebcam,
        webcamDeviceId: webcamDeviceId,
        webcamTargetPath: webcamTargetPath,
        webcamMirrored: webcamMirrored,
        countdownSeconds: countdownSeconds,
        result: result
      )

    case "pauseScreenRecording":
      recordingSession?.pause()
      updateRecordingHudState()
      result(true)

    case "resumeScreenRecording":
      recordingSession?.resume()
      updateRecordingHudState()
      result(true)

    case "stopScreenRecording":
      stopNativeScreenRecording(cancel: false, result: result)

    // Gene - Nov, 24, 2026: Honor optional restoreWindow argument when cancelling a recording (e.g. false during restartRecording).
    // case "cancelScreenRecording":
    //   stopNativeScreenRecording(cancel: true, result: result)
    case "cancelScreenRecording":
      let restoreWindow = (call.arguments as? [String: Any])?["restoreWindow"] as? Bool ?? true
      stopNativeScreenRecording(cancel: true, restoreWindow: restoreWindow, result: result)

    case "extractVideoFrame":
      guard
        let args = call.arguments as? [String: Any],
        let videoPath = args["videoPath"] as? String,
        let targetPath = args["targetPath"] as? String
      else {
        result(nil)
        return
      }
      let timestampMs = (args["timestampMs"] as? NSNumber)?.int64Value ?? (args["timestampMs"] as? Int64) ?? 0
      extractFrameFromVideo(videoPath: videoPath, timestampMs: timestampMs, targetPath: targetPath, result: result)

    case "trimVideo":
      guard
        let args = call.arguments as? [String: Any],
        let videoPath = args["videoPath"] as? String,
        let targetPath = args["targetPath"] as? String
      else {
        result(nil)
        return
      }
      let startMs = (args["startMs"] as? NSNumber)?.int64Value ?? (args["startMs"] as? Int64) ?? 0
      let endMs = (args["endMs"] as? NSNumber)?.int64Value ?? (args["endMs"] as? Int64) ?? 0
      trimVideoFile(videoPath: videoPath, startMs: startMs, endMs: endMs, targetPath: targetPath, result: result)

    case "cutVideo":
      guard
        let args = call.arguments as? [String: Any],
        let videoPath = args["videoPath"] as? String,
        let targetPath = args["targetPath"] as? String
      else {
        result(nil)
        return
      }
      let cutStartMs = (args["cutStartMs"] as? NSNumber)?.int64Value ?? (args["cutStartMs"] as? Int64) ?? 0
      let cutEndMs = (args["cutEndMs"] as? NSNumber)?.int64Value ?? (args["cutEndMs"] as? Int64) ?? 0
      cutVideoFile(videoPath: videoPath, cutStartMs: cutStartMs, cutEndMs: cutEndMs, targetPath: targetPath, result: result)

    case "exportVideoAsGif":
      guard
        let args = call.arguments as? [String: Any],
        let videoPath = args["videoPath"] as? String,
        let targetPath = args["targetPath"] as? String
      else {
        result(nil)
        return
      }
      let startMs = (args["startMs"] as? NSNumber)?.int64Value ?? (args["startMs"] as? Int64) ?? 0
      let endMs = (args["endMs"] as? NSNumber)?.int64Value ?? (args["endMs"] as? Int64) ?? 0
      let gifFps = (args["fps"] as? NSNumber)?.intValue ?? (args["fps"] as? Int) ?? 15
      let maxWidth = (args["maxWidth"] as? NSNumber)?.intValue ?? (args["maxWidth"] as? Int) ?? 0
      exportVideoAsGif(videoPath: videoPath, targetPath: targetPath, startMs: startMs, endMs: endMs, fps: gifFps, maxWidth: maxWidth, result: result)

    // Gene - Dec, 26, 2026: wire Phase 3A studio video/GIF export and cancellation handlers
    case "exportStudioVideo":
      guard
        let args = call.arguments as? [String: Any],
        let recipe = StudioExportRecipe.parse(args)
      else {
        result(nil)
        return
      }
      startStudioExport(recipe: recipe, asGif: false, result: result)

    case "exportStudioGif":
      guard
        let args = call.arguments as? [String: Any],
        let recipe = StudioExportRecipe.parse(args)
      else {
        result(nil)
        return
      }
      startStudioExport(recipe: recipe, asGif: true, result: result)

    case "cancelStudioExport":
      studioExporter?.cancel()
      result(nil)

    case "createVideoPlayer":
      guard
        let args = call.arguments as? [String: Any],
        let videoPath = args["videoPath"] as? String
      else {
        result(nil)
        return
      }
      createNativeVideoPlayer(videoPath: videoPath, result: result)

    case "playVideo":
      if let tid = ((call.arguments as? [String: Any])?["textureId"] as? NSNumber)?.int64Value {
        videoPlayers[tid]?.play()
      }
      result(nil)

    case "pauseVideo":
      if let tid = ((call.arguments as? [String: Any])?["textureId"] as? NSNumber)?.int64Value {
        videoPlayers[tid]?.pause()
      }
      result(nil)

    case "seekVideo":
      if
        let args = call.arguments as? [String: Any],
        let tid = (args["textureId"] as? NSNumber)?.int64Value
      {
        let posMs = (args["positionMs"] as? NSNumber)?.int64Value ?? 0
        videoPlayers[tid]?.seek(toMs: posMs)
      }
      result(nil)

    case "setVideoVolume":
      if
        let args = call.arguments as? [String: Any],
        let tid = (args["textureId"] as? NSNumber)?.int64Value
      {
        let vol = (args["volume"] as? NSNumber)?.floatValue ?? 1.0
        videoPlayers[tid]?.setVolume(vol)
      }
      result(nil)

    case "setVideoMuted":
      if
        let args = call.arguments as? [String: Any],
        let tid = (args["textureId"] as? NSNumber)?.int64Value
      {
        let muted = (args["muted"] as? Bool) ?? false
        videoPlayers[tid]?.setMuted(muted)
      }
      result(nil)

    case "setVideoSpeed":
      if
        let args = call.arguments as? [String: Any],
        let tid = (args["textureId"] as? NSNumber)?.int64Value
      {
        let spd = (args["speed"] as? NSNumber)?.floatValue ?? 1.0
        videoPlayers[tid]?.setSpeed(spd)
      }
      result(nil)

    case "disposeVideoPlayer":
      if let tid = ((call.arguments as? [String: Any])?["textureId"] as? NSNumber)?.int64Value {
        if let player = videoPlayers.removeValue(forKey: tid) {
          player.dispose()
        }
      }
      result(nil)

    // Gene - Dec, 20, 2026: expose close-to-menu-bar setting to Dart to match Windows tray behavior
    case "setCloseToTray":
      let enabled = ((call.arguments as? [String: Any])?["enabled"] as? Bool) ?? true
      closeToTrayEnabled = enabled
      UserDefaults.standard.set(enabled, forKey: Self.closeToTrayDefaultsKey)
      DispatchQueue.main.async { [weak self] in
        self?.keepInMenuBarItem?.state = enabled ? .on : .off
      }
      result(true)

    case "getCloseToTray":
      result(closeToTrayEnabled)

    // Gene - Dec, 20, 2026: floating always-on-top pin panel handlers
    case "pinImage":
      guard
        let args = call.arguments as? [String: Any],
        let typedBytes = args["bytes"] as? FlutterStandardTypedData,
        !typedBytes.data.isEmpty
      else {
        result(nil)
        return
      }
      let title = (args["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
      let pngData = typedBytes.data
      DispatchQueue.main.async { [weak self] in
        result(self?.createPinnedPanel(pngData: pngData, title: title))
      }

    case "closeAllPins":
      DispatchQueue.main.async { [weak self] in
        result(self?.closeAllPinnedPanels() ?? 0)
      }

    // Gene - Dec, 26, 2026: frontmost check, theme sync, and quick-access floating overlay channel handlers
    case "isMainWindowFrontmost":
      let check: () -> Void = { [weak self] in
        let win = self?.resolveMainWindow()
        let frontmost = NSApp.isActive && (win?.isVisible ?? false) && !(win?.isMiniaturized ?? true)
        result(frontmost)
      }
      if Thread.isMainThread {
        check()
      } else {
        DispatchQueue.main.async(execute: check)
      }

    case "setWindowTheme":
      let args = call.arguments as? [String: Any]
      let isDark = (args?["darkMode"] as? Bool) ?? (args?["isDark"] as? Bool) ?? false
      DispatchQueue.main.async { [weak self] in
        self?.quickAccessController.setTheme(isDark: isDark)
        result(nil)
      }

    case "showQuickAccessOverlay":
      guard
        let args = call.arguments as? [String: Any],
        let id = args["id"] as? String,
        !id.isEmpty,
        let imagePath = args["imagePath"] as? String,
        !imagePath.isEmpty
      else {
        result(false)
        return
      }
      let title = (args["title"] as? String) ?? "SnipSnap Capture"
      let isDark = (args["isDark"] as? Bool) ?? false
      let autoDismissSeconds = (args["autoDismissSeconds"] as? NSNumber)?.intValue
        ?? (args["autoDismissSeconds"] as? Int)
        ?? 8
      let maxVisibleCards = (args["maxVisibleCards"] as? NSNumber)?.intValue
        ?? (args["maxVisibleCards"] as? Int)
        ?? 3
      let initialBadge = args["initialBadge"] as? String
      DispatchQueue.main.async { [weak self] in
        guard
          let self = self,
          let image = NSImage(contentsOfFile: imagePath),
          image.isValid,
          !image.representations.isEmpty,
          image.size.width > 0,
          image.size.height > 0
        else {
          result(false)
          return
        }
        self.quickAccessController.showCard(
          id: id,
          image: image,
          imagePath: imagePath,
          title: title,
          isDark: isDark,
          autoDismissSeconds: autoDismissSeconds,
          maxVisibleCards: maxVisibleCards,
          initialBadge: initialBadge
        )
        result(true)
      }

    case "dismissQuickAccessOverlay":
      let id = (call.arguments as? [String: Any])?["id"] as? String ?? ""
      DispatchQueue.main.async { [weak self] in
        if !id.isEmpty {
          self?.quickAccessController.dismissCard(id: id, notifyDart: false)
        }
        result(nil)
      }

    case "dismissAllQuickAccessOverlays":
      DispatchQueue.main.async { [weak self] in
        self?.quickAccessController.dismissAll(notifyDart: false)
        result(nil)
      }

    case "showQuickAccessFeedback":
      let args = call.arguments as? [String: Any]
      let id = args?["id"] as? String ?? ""
      let message = args?["message"] as? String ?? ""
      DispatchQueue.main.async { [weak self] in
        if !id.isEmpty, !message.isEmpty {
          self?.quickAccessController.showFeedback(id: id, message: message)
        }
        result(nil)
      }

    default:
      result(FlutterMethodNotImplemented)
    }
  }

  // MARK: - Full Screen Capture

  // Gene - Nov, 20, 2026: Switched full-screen still capture to ScreenCaptureKit (macOS 14+ SCScreenshotManager) with off-main-thread ImageIO PNG encoding (saveImageFast), falling back cleanly on macOS 13.
  // Old implementation:
  // private func captureFullScreen(targetPath: String, result: @escaping FlutterResult) {
  //   DispatchQueue.main.async {
  //     let screen = NSScreen.main ?? NSScreen.screens.first
  //     guard let screen = screen else {
  //       result(FlutterError(code: "no_screen", message: "No active screen found", details: nil))
  //       return
  //     }
  //
  //     guard let image = self.captureScreenImage(for: screen) else {
  //       result(FlutterError(code: "capture_failed", message: "Failed to capture screen image", details: nil))
  //       return
  //     }
  //
  //     if self.saveImage(image, toPath: targetPath) {
  //       result(targetPath)
  //     } else {
  //       result(FlutterError(code: "save_failed", message: "Failed to save screenshot file", details: nil))
  //     }
  //   }
  // }
  private func captureFullScreen(targetPath: String, result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      let screen = NSScreen.main ?? NSScreen.screens.first
      guard let screen = screen else {
        result(FlutterError(code: "no_screen", message: "No active screen found", details: nil))
        return
      }

      // Gene - Dec, 02, 2026: Match updated captureAllScreensForOverlay signature and surface permission_denied cleanly on -3801.
      // Old implementation:
      // self.captureAllScreensForOverlay(screens: [screen]) { [weak self] images in
      self.captureAllScreensForOverlay(screens: [screen]) { [weak self] images, userDeclined in
        guard let self = self else { return }
        if userDeclined {
          result(FlutterError(code: "permission_denied", message: "Screen Recording permission denied", details: nil))
          return
        }
        guard let image = images[screen] else {
          result(FlutterError(code: "capture_failed", message: "Failed to capture screen image", details: nil))
          return
        }
        DispatchQueue.global(qos: .userInitiated).async {
          let ok = self.saveImageFast(image, toPath: targetPath)
          DispatchQueue.main.async {
            if ok {
              result(targetPath)
            } else {
              result(FlutterError(code: "save_failed", message: "Failed to save screenshot file", details: nil))
            }
          }
        }
      }
    }
  }

  // MARK: - Interactive Capture

  // Gene - Oct, 27, 2026: Explicit weak self in outer DispatchQueue.main.async to eliminate Swift implicit-strong-capture warnings.
  // Gene - Nov, 08, 2026: Added initialMode and onRecordCapture callback to startInteractiveCapture so users can initiate Whole Screen or Area screen recording directly from the overlay.
  // Gene - Nov, 13, 2026: Pass OverlayRecordOptions to CaptureOverlayWindow and return extended record: string with fps, audio toggles, cursor, click highlights, fullscreen flag, and URI-encoded mic ID.
  // Old implementation:
  // private func startInteractiveCapture(targetPath: String, initialMode: String = "capture", result: @escaping FlutterResult) {
  //   DispatchQueue.main.async { [weak self] in
  //     guard let self = self else { return }
  //     ...
  //     let overlayWindow = CaptureOverlayWindow(
  //       screen: screen,
  //       screenImage: image,
  //       initialMode: initialMode,
  //       ...
  //       onRecordCapture: { [weak self] selRect in
  //         let resultString = String(format: "record:%.1f:%.1f:%.1f:%.1f", quartzX, quartzY, quartzW, quartzH)
  //         self.finishWithResult(resultString)
  //       },
  //     )
  //   }
  // }
  // Gene - Dec, 26, 2026: accept keepMainWindowHidden and emit last captured Quartz rect from onCapture
  // Old implementation:
  // private func startInteractiveCapture(
  //   targetPath: String,
  //   initialMode: String = "capture",
  //   initialRecordOptions: OverlayRecordOptions = OverlayRecordOptions(),
  //   result: @escaping FlutterResult
  // ) {
  //   DispatchQueue.main.async { [weak self] in
  //     ...
  //     self.cleanup()
  //     self.activeResult = result
  //     self.interactiveCaptureGeneration += 1
  //     let gen = self.interactiveCaptureGeneration
  //     ...
  //     self.presentInteractiveOverlayWindows(
  //       screens: screens,
  //       screenImages: screenImages,
  //       targetPath: targetPath,
  //       initialMode: initialMode,
  //       initialRecordOptions: initialRecordOptions
  //     )
  //   }
  // }
  private func startInteractiveCapture(
    targetPath: String,
    initialMode: String = "capture",
    initialRecordOptions: OverlayRecordOptions = OverlayRecordOptions(),
    keepMainWindowHidden: Bool = false,
    result: @escaping FlutterResult
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      if let priorResult = self.activeResult {
        self.activeResult = nil
        priorResult(nil)
      }
      self.cleanup()
      self.keepMainWindowHiddenForInteractiveCapture = keepMainWindowHidden
      self.activeResult = result
      self.interactiveCaptureGeneration += 1
      let gen = self.interactiveCaptureGeneration

      let screens = NSScreen.screens
      if screens.isEmpty {
        self.finishWithResult(nil)
        return
      }

      self.captureAllScreensForOverlay(screens: screens) { [weak self] screenImages, userDeclined in
        guard let self = self, gen == self.interactiveCaptureGeneration else { return }
        if userDeclined {
          self.finishWithResult(nil)
          return
        }
        self.presentInteractiveOverlayWindows(
          screens: screens,
          screenImages: screenImages,
          targetPath: targetPath,
          initialMode: initialMode,
          initialRecordOptions: initialRecordOptions
        )
      }
    }
  }

  private func presentInteractiveOverlayWindows(
    screens: [NSScreen],
    screenImages: [NSScreen: CGImage],
    targetPath: String,
    initialMode: String,
    initialRecordOptions: OverlayRecordOptions
  ) {
    // Create overlay window for each screen
    for screenItem in screens {
      let image = screenImages[screenItem]
      let overlayWindow = CaptureOverlayWindow(
        screen: screenItem,
        screenImage: image,
        initialMode: initialMode,
        initialRecordOptions: initialRecordOptions,
        // Gene - Nov, 24, 2026: Compare exact NSWindow identity rather than weak NSScreen pointers so clicking the overlay never clears its own active selection/toolbar.
        // Old implementation:
        // onActivateScreen: { [weak self, weak screenItem] in
        //   guard let self = self else { return }
        //   for win in self.activeWindows where win.screen !== screenItem {
        //     win.clearOverlaySelection()
        //   }
        // },
        onActivateScreen: { [weak self] activeWindow in
          guard let self = self else { return }
          for win in self.activeWindows where win !== activeWindow {
            win.clearOverlaySelection()
          }
        },
        // Old implementation:
        // onCapture: { [weak self] capturedImage in
        //   guard let self = self else { return }
        //   guard let capturedImage = capturedImage else {
        //     self.finishWithResult(nil)
        //     return
        //   }
        //   // Dismiss overlay panels immediately so UI feels instantaneous while ImageIO writes PNG off-main-thread.
        //   let pending = self.activeResult
        //   self.activeResult = nil
        //   self.cleanup()
        //   DispatchQueue.global(qos: .userInitiated).async {
        //     let ok = self.saveImageFast(capturedImage, toPath: targetPath)
        //     DispatchQueue.main.async {
        //       pending?(ok ? targetPath : nil)
        //     }
        //   }
        // },
        onCapture: { [weak self] capturedImage, selRect in
          guard let self = self else { return }
          guard let capturedImage = capturedImage else {
            self.finishWithResult(nil)
            return
          }
          if let selRect = selRect, selRect.width >= 1, selRect.height >= 1 {
            let screenFrame = screenItem.frame
            let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
            let quartzX = screenFrame.origin.x + selRect.origin.x
            let quartzY = primaryHeight - (screenFrame.origin.y + selRect.origin.y + selRect.height)
            let quartzW = selRect.width
            let quartzH = selRect.height
            let regionPayload: [String: Any] = [
              "x": Double(quartzX),
              "y": Double(quartzY),
              "width": Double(quartzW),
              "height": Double(quartzH),
              "coordinateSpace": "quartzPoints",
            ]
            if Thread.isMainThread {
              self.channel?.invokeMethod("onLastCaptureRegion", arguments: regionPayload)
            } else {
              DispatchQueue.main.async { [weak self] in
                self?.channel?.invokeMethod("onLastCaptureRegion", arguments: regionPayload)
              }
            }
          }
          // Dismiss overlay panels immediately so UI feels instantaneous while ImageIO writes PNG off-main-thread.
          let pending = self.activeResult
          self.activeResult = nil
          self.cleanup()
          DispatchQueue.global(qos: .userInitiated).async {
            let ok = self.saveImageFast(capturedImage, toPath: targetPath)
            DispatchQueue.main.async {
              pending?(ok ? targetPath : nil)
            }
          }
        },
        onPanoramicCapture: { [weak self] selRect in
          guard let self = self else { return }
          let screenFrame = screenItem.frame
          let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
          let quartzX = screenFrame.origin.x + selRect.origin.x
          let quartzY = primaryHeight - (screenFrame.origin.y + selRect.origin.y + selRect.height)
          let quartzW = selRect.width
          let quartzH = selRect.height
          let resultString = String(format: "scrolling:%.1f:%.1f:%.1f:%.1f", quartzX, quartzY, quartzW, quartzH)
          self.finishWithResult(resultString)
          // Gene - Dec, 20, 2026: use resolveMainWindow so NSStatusBarWindow is never treated as the main window
          // let mainWin = NSApp.windows.first(where: { !($0 is NSPanel) })
          let mainWin = self.resolveMainWindow()
          self.lastHiddenMainWindowScreen = mainWin?.screen
          self.isMainWindowHiddenForCapture = true
          mainWin?.orderOut(nil)
        },
        onRecordCapture: { [weak self] selRect, opts in
          guard let self = self else { return }
          let screenFrame = screenItem.frame
          let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
          let quartzX = screenFrame.origin.x + selRect.origin.x
          let quartzY = primaryHeight - (screenFrame.origin.y + selRect.origin.y + selRect.height)
          let quartzW = selRect.width
          let quartzH = selRect.height
          let encodedMic = (opts.micDeviceId ?? "").addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
          let resultString = String(
            format: "record:%.1f:%.1f:%.1f:%.1f:%d:%d:%d:%d:%d:%d:%@",
            quartzX,
            quartzY,
            quartzW,
            quartzH,
            opts.fps,
            opts.recordMic ? 1 : 0,
            opts.recordSystemAudio ? 1 : 0,
            opts.recordCursor ? 1 : 0,
            opts.highlightClicks ? 1 : 0,
            opts.isFullScreen ? 1 : 0,
            encodedMic
          )
          self.finishWithResult(resultString)
        },
        onCancel: { [weak self] in
          self?.finishWithResult(nil)
        }
      )
      self.activeWindows.append(overlayWindow)
      overlayWindow.orderFrontRegardless()
    }

    let mouseLoc = NSEvent.mouseLocation
    let cursorOverlayWindow = self.activeWindows.first(where: {
      NSMouseInRect(mouseLoc, $0.frame, false) || $0.frame.contains(mouseLoc)
    })
    (cursorOverlayWindow ?? self.activeWindows.first)?.makeKey()

    let escapeKeyCode: UInt16 = 53
    self.localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
      if event.keyCode == escapeKeyCode {
        self?.finishWithResult(nil)
        return nil
      }
      return event
    }

    self.globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
      if event.keyCode == escapeKeyCode {
        self?.finishWithResult(nil)
      }
    }
  }

  // Gene - Dec, 02, 2026: Pass explicit userDeclined flag from captureAllScreensForOverlay so interactive capture aborts cleanly on ScreenCaptureKit -3801 instead of presenting blank overlays.
  private func captureAllScreensForOverlay(
    screens: [NSScreen],
    completion: @escaping ([NSScreen: CGImage], Bool) -> Void
  ) {
    if #available(macOS 14.0, *) {
      let screenInfos: [(screen: NSScreen, displayID: CGDirectDisplayID, pixelW: Int, pixelH: Int)] = screens.map { s in
        let num = (s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        let scale = s.backingScaleFactor > 0 ? s.backingScaleFactor : 1.0
        return (
          screen: s,
          displayID: CGDirectDisplayID(num),
          pixelW: max(1, Int((s.frame.width * scale).rounded())),
          pixelH: max(1, Int((s.frame.height * scale).rounded()))
        )
      }
      SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, err in
        guard let self = self else { return }
        // Gene - Dec, 01, 2026: Cache live ScreenCaptureKit authorization and avoid triggering a second legacy CG prompt when the user declined ScreenCaptureKit (-3801).
        guard err == nil, let scContent = content, !scContent.displays.isEmpty else {
          if CapturePlugin.isScreenCaptureUserDeclinedError(err) {
            self.liveScreenCaptureVerified = false
            DispatchQueue.main.async {
              completion([:], true)
            }
            return
          }
          self.captureAllScreensLegacyParallel(screens: screens) { imgs in
            completion(imgs, false)
          }
          return
        }
        self.liveScreenCaptureVerified = true
        let lock = NSLock()
        var results: [NSScreen: CGImage] = [:]
        let group = DispatchGroup()
        for info in screenInfos {
          guard let matchedDisplay = scContent.displays.first(where: { $0.displayID == info.displayID }) else {
            continue
          }
          group.enter()
          let filter = SCContentFilter(display: matchedDisplay, excludingWindows: [])
          let config = SCStreamConfiguration()
          config.width = info.pixelW
          config.height = info.pixelH
          config.showsCursor = false
          config.pixelFormat = kCVPixelFormatType_32BGRA
          SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { cgImage, _ in
            if let cgImage = cgImage {
              lock.lock()
              results[info.screen] = cgImage
              lock.unlock()
            }
            group.leave()
          }
        }
        group.notify(queue: .main) {
          if results.count < screens.count {
            for s in screens where results[s] == nil {
              if let fallback = self.captureScreenImage(for: s) {
                results[s] = fallback
              }
            }
          }
          completion(results, false)
        }
      }
      return
    }
    captureAllScreensLegacyParallel(screens: screens) { imgs in
      completion(imgs, false)
    }
  }

  private func captureAllScreensLegacyParallel(
    screens: [NSScreen],
    completion: @escaping ([NSScreen: CGImage]) -> Void
  ) {
    let lock = NSLock()
    var results: [NSScreen: CGImage] = [:]
    let group = DispatchGroup()
    for screenItem in screens {
      group.enter()
      DispatchQueue.global(qos: .userInitiated).async {
        if let img = self.captureScreenImage(for: screenItem) {
          lock.lock()
          results[screenItem] = img
          lock.unlock()
        }
        group.leave()
      }
    }
    group.notify(queue: .main) {
      completion(results)
    }
  }

  private func finishWithResult(_ value: Any?) {
    DispatchQueue.main.async {
      let res = self.activeResult
      self.activeResult = nil
      self.cleanup()
      res?(value)
    }
  }

  private func cleanup() {
    interactiveCaptureGeneration += 1
    // Gene - Dec, 26, 2026: clear interactive keep-hidden flag without activating or showing mainWin
    keepMainWindowHiddenForInteractiveCapture = false
    if let local = localKeyMonitor {
      NSEvent.removeMonitor(local)
      localKeyMonitor = nil
    }
    if let global = globalKeyMonitor {
      NSEvent.removeMonitor(global)
      globalKeyMonitor = nil
    }
    for window in activeWindows {
      window.stopOverlayResources()
      window.orderOut(nil)
    }
    activeWindows.removeAll()
  }

  // MARK: - Screen Capture Helper

  private func captureScreenImage(for screen: NSScreen) -> CGImage? {
    if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
      let displayID = CGDirectDisplayID(screenNumber.uint32Value)
      if let image = CGDisplayCreateImage(displayID) {
        return image
      }
    }

    // Fallback: window list capture for screen bounds
    let screenFrame = screen.frame
    let primaryHeight = NSScreen.screens.first?.frame.height ?? screenFrame.height
    let cgRect = CGRect(
      x: screenFrame.origin.x,
      y: primaryHeight - screenFrame.origin.y - screenFrame.height,
      width: screenFrame.width,
      height: screenFrame.height
    )
    return CGWindowListCreateImage(cgRect, .optionOnScreenOnly, kCGNullWindowID, .bestResolution)
  }

  // MARK: - Save PNG Helper

  // Gene - Nov, 20, 2026: Native ScreenCaptureKit + Rust scrolling capture orchestrator and main window restoration helpers.
  private func startNativeScrollingCapture(
    quartzRect: CGRect,
    targetPath: String,
    maxDimension: Int,
    axisMode: Int,
    result: @escaping FlutterResult
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else {
        result(false)
        return
      }
      self.scrollingEngine?.cancel()
      self.scrollingEngine = nil

      // Gene - Dec, 20, 2026: use resolveMainWindow so NSStatusBarWindow is never treated as the main window
      // let mainWin = NSApp.windows.first(where: { !($0 is NSPanel) }) ?? NSApp.windows.first
      let mainWin = self.resolveMainWindow()
      var excluded: [Int] = []
      if let mainWin = mainWin {
        excluded.append(mainWin.windowNumber)
        self.lastHiddenMainWindowScreen = mainWin.screen
        self.isMainWindowHiddenForCapture = true
        mainWin.orderOut(nil)
      }

      let engine = ScrollingCaptureEngine(
        quartzRect: quartzRect,
        targetPath: targetPath,
        maxDimension: maxDimension,
        axisMode: axisMode,
        excludedWindowNumbers: excluded,
        onProgress: { [weak self] progress in
          var args: [String: Any] = [
            "width": progress.width,
            "height": progress.height,
            "frameCount": progress.frameCount,
            "axis": Int(progress.axis),
            "status": Int(progress.statusCode),
            "isPaused": progress.isPaused,
            "isAutoScrolling": progress.isAutoScrolling,
          ]
          if let warn = progress.warningMessage {
            args["warning"] = warn
          }
          self?.channel?.invokeMethod("onScrollingProgress", arguments: args)
        },
        onCompleted: { [weak self] completed in
          guard let self = self else { return }
          self.scrollingEngine = nil
          self.restoreMainWindowAfterScrolling()
          self.channel?.invokeMethod(
            "onScrollingCompleted",
            arguments: [
              "path": completed.path,
              "width": completed.width,
              "height": completed.height,
              "frameCount": completed.frameCount,
              "axis": Int(completed.axis),
              "truncated": completed.truncated,
            ]
          )
        },
        onCancel: { [weak self] in
          guard let self = self else { return }
          self.scrollingEngine = nil
          self.restoreMainWindowAfterScrolling()
          self.channel?.invokeMethod("onScrollingCancel", arguments: nil)
        },
        onError: { [weak self] message in
          guard let self = self else { return }
          self.scrollingEngine = nil
          self.restoreMainWindowAfterScrolling()
          self.channel?.invokeMethod("onScrollingError", arguments: ["message": message])
        }
      )

      self.scrollingEngine = engine
      engine.start { started in
        DispatchQueue.main.async {
          if !started {
            if self.scrollingEngine === engine {
              self.scrollingEngine = nil
            }
            self.restoreMainWindowAfterScrolling()
          }
          result(started)
        }
      }
    }
  }

  private func restoreMainWindowAfterScrolling() {
    DispatchQueue.main.async { [weak self] in
      self?.isMainWindowHiddenForCapture = false
      self?.lastHiddenMainWindowScreen = nil
      // Gene - Dec, 20, 2026: use resolveMainWindow so NSStatusBarWindow is never treated as the main window
      // let mainWin = NSApp.windows.first(where: { !($0 is NSPanel) }) ?? NSApp.windows.first
      let mainWin = self?.resolveMainWindow()
      mainWin?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  // Gene - Oct, 27, 2026: Added showScrollingHud, updateScrollingHud, and closeScrollingHud for native floating HUD and viewport outline.
  private func showScrollingHud(for rect: CGRect) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.closeScrollingHudInternal()

      let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080.0
      let appKitY = primaryHeight - (rect.origin.y + rect.height)
      let guideFrame = NSRect(x: rect.origin.x, y: appKitY, width: rect.width, height: rect.height)

      let guideWin = ScrollingGuideWindow(contentRect: guideFrame)
      self.scrollingGuideWindow = guideWin
      guideWin.orderFrontRegardless()

      let hudW: CGFloat = 310
      let hudH: CGFloat = 38
      var hudY = guideFrame.minY - hudH - 10
      if hudY < 20 {
        hudY = min(guideFrame.maxY + 10, primaryHeight - hudH - 20)
      }
      let screenWidth = NSScreen.screens.first?.frame.width ?? 1920
      let hudX = max(10, min(guideFrame.midX - hudW / 2, screenWidth - hudW - 10))
      let hudFrame = NSRect(x: hudX, y: hudY, width: hudW, height: hudH)

      let hudWin = ScrollingHudWindow(
        contentRect: hudFrame,
        onDone: { [weak self] in
          self?.finishScrollingSession()
        },
        onCancel: { [weak self] in
          self?.cancelScrollingSession()
        }
      )
      self.scrollingHudWindow = hudWin
      hudWin.orderFrontRegardless()

      let escapeKeyCode: UInt16 = 53
      let returnKeyCode: UInt16 = 36
      let numpadEnterKeyCode: UInt16 = 76
      self.scrollingKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
        if event.keyCode == escapeKeyCode {
          self?.cancelScrollingSession()
        } else if event.keyCode == returnKeyCode || event.keyCode == numpadEnterKeyCode {
          self?.finishScrollingSession()
        }
      }
      self.scrollingLocalKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
        if event.keyCode == escapeKeyCode {
          self?.cancelScrollingSession()
          return nil
        } else if event.keyCode == returnKeyCode || event.keyCode == numpadEnterKeyCode {
          self?.finishScrollingSession()
          return nil
        }
        return event
      }
    }
  }

  private func finishScrollingSession() {
    DispatchQueue.main.async { [weak self] in
      self?.channel?.invokeMethod("onScrollingDone", arguments: nil)
    }
  }

  private func cancelScrollingSession() {
    DispatchQueue.main.async { [weak self] in
      self?.channel?.invokeMethod("onScrollingCancel", arguments: nil)
    }
  }

  private func updateScrollingHud(height: Int, frameCount: Int) {
    DispatchQueue.main.async { [weak self] in
      if let hudView = self?.scrollingHudWindow?.contentView as? ScrollingHudView {
        hudView.update(height: height, frameCount: frameCount)
      }
    }
  }

  private func closeScrollingHudInternal() {
    if let local = scrollingLocalKeyMonitor {
      NSEvent.removeMonitor(local)
      scrollingLocalKeyMonitor = nil
    }
    if let global = scrollingKeyMonitor {
      NSEvent.removeMonitor(global)
      scrollingKeyMonitor = nil
    }
    scrollingGuideWindow?.orderOut(nil)
    scrollingGuideWindow = nil
    scrollingHudWindow?.orderOut(nil)
    scrollingHudWindow = nil
  }

  private func closeScrollingHud() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.closeScrollingHudInternal()

      // Restore and activate SnipSnap's main window now that scrolling capture is complete
      // Gene - Dec, 20, 2026: use resolveMainWindow so NSStatusBarWindow is never treated as the main window
      // if let mainWin = NSApp.windows.first {
      //   mainWin.makeKeyAndOrderFront(nil)
      // }
      if let mainWin = self.resolveMainWindow() {
        mainWin.makeKeyAndOrderFront(nil)
      }
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  // MARK: - Native Screen & Area Recording (AVAssetWriter H.264 MP4)

  // Gene - Nov, 08, 2026: Added startNativeScreenRecording, stopNativeScreenRecording, updateRecordingHudState, extractFrameFromVideo, and trimVideoFile.
  // Gene - Nov, 13, 2026: Upgraded to ScreenCaptureKit (SCStream + system audio + mic mixer), fixed Retina coordinate double-division, added 3-2-1 countdown, click highlight overlay, menu-bar stop item, zero-tolerance frame extraction, cutVideoFile, exportVideoAsGif, and FlutterTexture video player.
  /*
  // Old implementation (Nov, 08, 2026):
  private func startNativeScreenRecording(
    targetPath: String,
    thumbnailPath: String,
    fullScreen: Bool,
    rect: CGRect,
    fps: Int,
    recordAudio: Bool,
    result: @escaping FlutterResult
  ) {
    ...
      if fullScreen || rect.width < 10 || rect.height < 10 {
        pointRect = CGRect(x: 0, y: 0, width: screenFrame.width, height: screenFrame.height)
      } else {
        // Incoming rect from captureInteractive is in Retina pixel coordinates
        pointRect = CGRect(
          x: rect.origin.x / scale,
          y: rect.origin.y / scale,
          width: rect.width / scale,
          height: rect.height / scale
        )
      }
    ...
      generator.requestedTimeToleranceBefore = CMTime(value: 50, timescale: 1000)
      generator.requestedTimeToleranceAfter = CMTime(value: 50, timescale: 1000)
  }
  */

  static func enumerateAudioInputDevices() -> [[String: Any]] {
    let deviceTypes: [AVCaptureDevice.DeviceType]
    if #available(macOS 14.0, *) {
      deviceTypes = [.microphone, .external]
    } else {
      deviceTypes = [.builtInMicrophone, .externalUnknown]
    }
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: deviceTypes,
      mediaType: .audio,
      position: .unspecified
    )
    let defaultUID = AVCaptureDevice.default(for: .audio)?.uniqueID
    var list: [[String: Any]] = []
    for dev in discovery.devices {
      list.append([
        "id": dev.uniqueID,
        "name": dev.localizedName,
        "isDefault": (dev.uniqueID == defaultUID)
      ])
    }
    return list
  }

  // Gene - Dec, 26, 2026: enumerate video input cameras with macOS 14+ device type support
  static func enumerateVideoInputDevices() -> [[String: Any]] {
    let deviceTypes: [AVCaptureDevice.DeviceType]
    if #available(macOS 14.0, *) {
      deviceTypes = [.builtInWideAngleCamera, .external]
    } else {
      deviceTypes = [.builtInWideAngleCamera, .externalUnknown]
    }
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: deviceTypes,
      mediaType: .video,
      position: .unspecified
    )
    let defaultUID = AVCaptureDevice.default(for: .video)?.uniqueID
    var list: [[String: Any]] = []
    for dev in discovery.devices {
      list.append([
        "id": dev.uniqueID,
        "name": dev.localizedName,
        "isDefault": (dev.uniqueID == defaultUID)
      ])
    }
    return list
  }

  private func screenForQuartzPoint(_ quartzPt: CGPoint) -> NSScreen {
    let primaryHeight = NSScreen.screens.first?.frame.height ?? 1080.0
    let appKitPt = NSPoint(x: quartzPt.x, y: primaryHeight - quartzPt.y)
    for scr in NSScreen.screens {
      if scr.frame.contains(appKitPt) {
        return scr
      }
    }
    return NSScreen.main ?? NSScreen.screens.first!
  }

  private func quartzRect(for screenItem: NSScreen) -> CGRect {
    let primaryHeight = NSScreen.screens.first?.frame.height ?? screenItem.frame.height
    let f = screenItem.frame
    return CGRect(
      x: f.origin.x,
      y: primaryHeight - (f.origin.y + f.height),
      width: f.width,
      height: f.height
    )
  }

  // Gene - Nov, 13, 2026: Resolve target NSScreen accurately across monitors using Quartz point containment, largest intersection area, mouse cursor location, or last hidden main-window screen.
  private func resolveTargetScreen(forQuartzRect rect: CGRect) -> NSScreen {
    let screens = NSScreen.screens
    if rect.width >= 10 && rect.height >= 10 {
      let midPt = CGPoint(x: rect.midX, y: rect.midY)
      for scr in screens {
        if quartzRect(for: scr).contains(midPt) {
          return scr
        }
      }
      var bestScreen: NSScreen?
      var bestArea: CGFloat = 0
      for scr in screens {
        let inter = quartzRect(for: scr).intersection(rect)
        if !inter.isNull {
          let area = inter.width * inter.height
          if area > bestArea {
            bestArea = area
            bestScreen = scr
          }
        }
      }
      if let best = bestScreen {
        return best
      }
    }

    let mousePt = NSEvent.mouseLocation
    for scr in screens {
      if NSMouseInRect(mousePt, scr.frame, false) || scr.frame.contains(mousePt) {
        return scr
      }
    }
    return lastHiddenMainWindowScreen ?? NSScreen.main ?? screens.first!
  }

  // Gene - Dec, 26, 2026: add recordKeystrokes param and pass it to MacScreenRecordingSession
  // private func startNativeScreenRecording(
  //   targetPath: String,
  //   thumbnailPath: String,
  //   fullScreen: Bool,
  //   rect: CGRect,
  //   fps: Int,
  //   recordAudio: Bool,
  //   microphoneDeviceId: String?,
  //   recordSystemAudio: Bool,
  //   recordCursor: Bool,
  //   highlightClicks: Bool,
  //   countdownSeconds: Int,
  //   result: @escaping FlutterResult
  // ) {
  // Gene - Dec, 26, 2026: accept optional webcam recording params and start MacWebcamRecorder alongside SCStream
  // private func startNativeScreenRecording(
  //   targetPath: String,
  //   thumbnailPath: String,
  //   fullScreen: Bool,
  //   rect: CGRect,
  //   fps: Int,
  //   recordAudio: Bool,
  //   microphoneDeviceId: String?,
  //   recordSystemAudio: Bool,
  //   recordCursor: Bool,
  //   highlightClicks: Bool,
  //   recordKeystrokes: Bool,
  //   countdownSeconds: Int,
  //   result: @escaping FlutterResult
  // ) {
  private func startNativeScreenRecording(
    targetPath: String,
    thumbnailPath: String,
    fullScreen: Bool,
    rect: CGRect,
    fps: Int,
    recordAudio: Bool,
    microphoneDeviceId: String?,
    recordSystemAudio: Bool,
    recordCursor: Bool,
    highlightClicks: Bool,
    recordKeystrokes: Bool,
    recordWebcam: Bool,
    webcamDeviceId: String?,
    webcamTargetPath: String?,
    webcamMirrored: Bool,
    countdownSeconds: Int,
    result: @escaping FlutterResult
  ) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      // Gene - Nov, 13, 2026: Also reject starting a new recording while a previous session is finalizing.
      // Old implementation:
      // if self.recordingSession != nil || self.countdownWindow != nil {
      if self.recordingSession != nil || self.stoppingSession != nil || self.countdownWindow != nil {
        result(FlutterError(code: "already_recording", message: "Screen recording is already active", details: nil))
        return
      }

      // Gene - Nov, 13, 2026: Resolve target screen across multi-monitor setups instead of probing (0,0) when a display region isn't specified.
      // Old implementation:
      // let probePoint = (rect.width >= 10 && rect.height >= 10)
      //   ? CGPoint(x: rect.midX, y: rect.midY)
      //   : CGPoint.zero
      // let targetScreen = self.screenForQuartzPoint(probePoint)
      let targetScreen = self.resolveTargetScreen(forQuartzRect: rect)
      let scale = targetScreen.backingScaleFactor
      let screenQuartz = self.quartzRect(for: targetScreen)

      let pointRect: CGRect
      if fullScreen || rect.width < 10 || rect.height < 10 {
        pointRect = screenQuartz
      } else {
        // rect from captureInteractive / Dart is already in Quartz points
        pointRect = rect
      }

      let displayNumber = targetScreen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
      let displayID = CGDirectDisplayID(displayNumber?.uint32Value ?? CGMainDisplayID())

      let session = MacScreenRecordingSession(
        targetPath: targetPath,
        thumbnailPath: thumbnailPath,
        displayID: displayID,
        screenQuartzFrame: screenQuartz,
        pointRect: pointRect,
        scale: scale,
        fps: max(15, min(60, fps)),
        recordAudio: recordAudio,
        microphoneDeviceId: microphoneDeviceId,
        recordSystemAudio: recordSystemAudio,
        recordCursor: recordCursor,
        recordKeystrokes: recordKeystrokes,
        onTick: { [weak self] elapsedMs, isPaused in
          DispatchQueue.main.async {
            guard let strongSelf = self else { return }
            if let hudView = strongSelf.recordingHudWindow?.contentView as? RecordingHudView {
              hudView.update(
                elapsedMs: elapsedMs,
                isPaused: isPaused,
                isMicEnabled: strongSelf.recordingSession?.recordAudio ?? false,
                isMicMuted: strongSelf.recordingSession?.isMicrophoneMuted ?? false
              )
            }
            strongSelf.updateMenuBarStatusItem(elapsedMs: elapsedMs, isPaused: isPaused)
          }
        },
        // Gene - Nov, 13, 2026: Guard stream error stop callback and always pass an error dictionary if finalization yields nil so Dart resets top-bar recording state.
        // Old implementation:
        // onStreamError: { [weak self] _ in
        //   DispatchQueue.main.async {
        //     guard let strongSelf = self else { return }
        //     strongSelf.stopNativeScreenRecording(cancel: false) { info in
        //       strongSelf.channel?.invokeMethod("onRecordingStopped", arguments: info)
        //     }
        //   }
        // }
        onStreamError: { [weak self] errMsg in
          DispatchQueue.main.async {
            guard let strongSelf = self, strongSelf.recordingSession != nil else { return }
            strongSelf.stopNativeScreenRecording(cancel: false) { info in
              let payload = info ?? ["error": errMsg.isEmpty ? "Could not finalize screen recording" : errMsg]
              strongSelf.channel?.invokeMethod("onRecordingStopped", arguments: payload)
            }
          }
        }
      )

      let launchSession: (@escaping (Bool) -> Void) -> Void = { [weak self] done in
        guard let strongSelf = self else {
          done(false)
          return
        }
        strongSelf.recordingSession = session
        var excludeWinNumbers: [Int] = []
        for win in NSApp.windows where win.sharingType == .none && win.windowNumber > 0 {
          excludeWinNumbers.append(win.windowNumber)
        }
        session.prepareAndStart(excludingWindowNumbers: excludeWinNumbers) { startedOk in
          DispatchQueue.main.async { [weak self] in
            guard let innerSelf = self else {
              done(false)
              return
            }
            if !startedOk {
              innerSelf.recordingSession = nil
              innerSelf.closeRecordingHudInternal()
              done(false)
              return
            }
            if recordCursor && highlightClicks {
              let hlWin = ClickHighlightOverlayWindow(screen: targetScreen)
              innerSelf.clickHighlightWindow = hlWin
              hlWin.orderFrontRegardless()
            }
            innerSelf.showRecordingHud(
              for: pointRect,
              screenItem: targetScreen,
              fullScreen: fullScreen || (rect.width < 10 || rect.height < 10)
            )
            innerSelf.installMenuBarStatusItem()
            // Gene - Dec, 26, 2026: start companion webcam recorder and preview bubble if authorized
            if recordWebcam,
               let camPath = webcamTargetPath,
               !camPath.isEmpty,
               AVCaptureDevice.authorizationStatus(for: .video) == .authorized
            {
              // Gene - Dec, 26, 2026: wrap session weakly via WeakSendableBox to avoid ImplicitStrongCapture warnings
              // let camRecorder = MacWebcamRecorder(
              //   targetPath: camPath,
              //   deviceId: webcamDeviceId,
              //   elapsedMsProvider: { [weak session] in session?.currentElapsedMs() ?? 0 },
              //   isPausedProvider: { [weak session] in session?.isPaused ?? false }
              // )
              let weakSessionBox = WeakSendableBox(session)
              let camRecorder = MacWebcamRecorder(
                targetPath: camPath,
                deviceId: webcamDeviceId,
                elapsedMsProvider: { weakSessionBox.value?.currentElapsedMs() ?? 0 },
                isPausedProvider: { weakSessionBox.value?.isPaused ?? false }
              )
              if let captureSession = camRecorder.prepareAndStart() {
                innerSelf.webcamRecorder = camRecorder
                let panel = WebcamPreviewPanel(
                  captureSession: captureSession,
                  on: targetScreen,
                  mirrored: webcamMirrored
                )
                innerSelf.webcamPreviewPanel = panel
                panel.orderFrontRegardless()
              } else {
                NSLog("SnipSnap webcam capture could not start; continuing screen recording without webcam")
              }
            }
            done(true)
          }
        }
      }

      if countdownSeconds > 0 {
        self.beginCountdown(
          seconds: countdownSeconds,
          on: targetScreen,
          selectionQuartzRect: pointRect,
          fullScreen: fullScreen || (rect.width < 10 || rect.height < 10),
          onFinished: {
            launchSession { startedOk in
              if !startedOk {
                self.channel?.invokeMethod("onRecordingCancelled", arguments: nil)
                self.restoreMainWindowIfHidden()
              }
            }
          },
          onCancelled: {
            self.channel?.invokeMethod("onRecordingCancelled", arguments: nil)
            self.restoreMainWindowIfHidden()
          }
        )
        result(true)
      } else {
        launchSession { startedOk in
          result(startedOk)
        }
      }
    }
  }

  private func beginCountdown(
    seconds: Int,
    on targetScreen: NSScreen,
    selectionQuartzRect: CGRect,
    fullScreen: Bool,
    onFinished: @escaping () -> Void,
    onCancelled: @escaping () -> Void
  ) {
    cancelCountdownInternal()
    let primaryHeight = NSScreen.screens.first?.frame.height ?? targetScreen.frame.height
    let appKitY = primaryHeight - (selectionQuartzRect.origin.y + selectionQuartzRect.height)
    let centerX = selectionQuartzRect.origin.x + selectionQuartzRect.width / 2.0
    let centerY = appKitY + selectionQuartzRect.height / 2.0
    let pillSize = NSSize(width: 170, height: 150)
    let panelRect = NSRect(
      x: centerX - pillSize.width / 2.0,
      y: centerY - pillSize.height / 2.0,
      width: pillSize.width,
      height: pillSize.height
    )

    if !fullScreen {
      let guideFrame = NSRect(
        x: selectionQuartzRect.origin.x,
        y: appKitY,
        width: selectionQuartzRect.width,
        height: selectionQuartzRect.height
      )
      let guideWin = ScrollingGuideWindow(contentRect: guideFrame)
      guideWin.sharingType = .none
      self.recordingGuideWindow = guideWin
      guideWin.orderFrontRegardless()
    }

    let cWin = CountdownOverlayWindow(contentRect: panelRect, initialValue: seconds)
    self.countdownWindow = cWin
    cWin.orderFrontRegardless()
    // Gene - Nov, 13, 2026: Make the non-activating countdown panel key so local Escape monitor receives Esc without requiring macOS Accessibility permission or activating the main app.
    cWin.makeKey()

    var remaining = seconds
    let escapeCode: UInt16 = 53
    self.countdownEscapeLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
      if ev.keyCode == escapeCode {
        self?.cancelCountdownInternal()
        onCancelled()
        return nil
      }
      return ev
    }
    self.countdownEscapeGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] ev in
      if ev.keyCode == escapeCode {
        self?.cancelCountdownInternal()
        onCancelled()
      }
    }

    let t = DispatchSource.makeTimerSource(queue: .main)
    t.schedule(deadline: .now() + 1.0, repeating: 1.0)
    t.setEventHandler { [weak self] in
      guard let strongSelf = self else { return }
      remaining -= 1
      if remaining <= 0 {
        strongSelf.cancelCountdownInternal(closeGuideWindow: false)
        onFinished()
      } else {
        strongSelf.countdownWindow?.updateValue(remaining)
      }
    }
    self.countdownTimer = t
    t.resume()
  }

  // Gene - Dec, 02, 2026: Close recordingGuideWindow when canceling a recording countdown (e.g. Esc key) so the red area frame is never stranded on screen.
  // Old implementation:
  // private func cancelCountdownInternal() {
  //   countdownTimer?.cancel()
  //   countdownTimer = nil
  //   ...
  //   countdownWindow?.orderOut(nil)
  //   countdownWindow = nil
  // }
  private func cancelCountdownInternal(closeGuideWindow: Bool = true) {
    countdownTimer?.cancel()
    countdownTimer = nil
    if let m = countdownEscapeLocalMonitor {
      NSEvent.removeMonitor(m)
      countdownEscapeLocalMonitor = nil
    }
    if let m = countdownEscapeGlobalMonitor {
      NSEvent.removeMonitor(m)
      countdownEscapeGlobalMonitor = nil
    }
    countdownWindow?.orderOut(nil)
    countdownWindow = nil
    if closeGuideWindow {
      recordingGuideWindow?.orderOut(nil)
      recordingGuideWindow = nil
    }
  }

  private func resolveMainWindow() -> NSWindow? {
    if let w = mainWindow { return w }
    if let w = NSApp.windows.first(where: { $0 is MainFlutterWindow }) {
      mainWindow = w
      return w
    }
    let fallback = NSApp.windows.first(where: {
      $0.contentViewController is FlutterViewController
    })
    mainWindow = fallback
    return fallback
  }

  private func restoreMainWindowIfHidden() {
    isMainWindowHiddenForCapture = false
    // Gene - Nov, 13, 2026: Clear tracked hidden main window screen when restoring visibility.
    lastHiddenMainWindowScreen = nil
    // Gene - Dec, 20, 2026: use resolveMainWindow so NSStatusBarWindow is never treated as the main window
    // let mainWin = NSApp.windows.first(where: { !($0 is NSPanel) }) ?? NSApp.windows.first
    let mainWin = resolveMainWindow()
    mainWin?.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  // Gene - Dec, 20, 2026: reuse one persistent NSStatusItem for both the idle menu bar icon and recording stop timer
  // private func installMenuBarStatusItem() {
  //   removeMenuBarStatusItem()
  //   let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  //   if let button = item.button {
  //     button.title = "● 00:00"
  //     button.target = self
  //     button.action = #selector(handleMenuBarStopClicked)
  //     button.toolTip = "SnipSnap Recording — Click to Stop"
  //   }
  //   recordingStatusItem = item
  // }
  //
  // private func updateMenuBarStatusItem(elapsedMs: Int, isPaused: Bool) {
  //   guard let button = recordingStatusItem?.button else { return }
  //   let secsTotal = max(0, elapsedMs / 1000)
  //   let prefix = isPaused ? "❚❚" : "●"
  //   button.title = String(format: "%@ %02d:%02d", prefix, secsTotal / 60, secsTotal % 60)
  // }
  //
  // private func removeMenuBarStatusItem() {
  //   if let item = recordingStatusItem {
  //     NSStatusBar.system.removeStatusItem(item)
  //     recordingStatusItem = nil
  //   }
  // }
  private func makeMenuBarIcon() -> NSImage? {
    if let symbol = NSImage(
      systemSymbolName: "camera.viewfinder",
      accessibilityDescription: "SnipSnap"
    ) ?? NSImage(
      systemSymbolName: "viewfinder",
      accessibilityDescription: "SnipSnap"
    ) {
      symbol.isTemplate = true
      return symbol
    }
    if let appIcon = NSApp.applicationIconImage?.copy() as? NSImage {
      appIcon.size = NSSize(width: 18, height: 18)
      return appIcon
    }
    return nil
  }

  private func buildTrayMenu() -> NSMenu {
    let menu = NSMenu()
    let openItem = NSMenuItem(
      title: "Open SnipSnap",
      action: #selector(handleMenuBarOpenClicked),
      keyEquivalent: ""
    )
    openItem.target = self
    menu.addItem(openItem)
    menu.addItem(NSMenuItem.separator())

    let areaItem = NSMenuItem(
      title: "Area Snip",
      action: #selector(handleMenuBarAreaSnipClicked),
      keyEquivalent: ""
    )
    areaItem.target = self
    menu.addItem(areaItem)

    // Gene - Dec, 26, 2026: add Repeat Last Region item to menu bar tray
    let repeatItem = NSMenuItem(
      title: "Repeat Last Region",
      action: #selector(menuBarRepeatLastRegion),
      keyEquivalent: ""
    )
    repeatItem.target = self
    menu.addItem(repeatItem)

    let fullItem = NSMenuItem(
      title: "Full Screen Snip",
      action: #selector(handleMenuBarFullScreenClicked),
      keyEquivalent: ""
    )
    fullItem.target = self
    menu.addItem(fullItem)

    let scrollItem = NSMenuItem(
      title: "Panoramic Scroll",
      action: #selector(handleMenuBarScrollingClicked),
      keyEquivalent: ""
    )
    scrollItem.target = self
    menu.addItem(scrollItem)

    let recordItem = NSMenuItem(
      title: "Record Area",
      action: #selector(handleMenuBarRecordAreaClicked),
      keyEquivalent: ""
    )
    recordItem.target = self
    menu.addItem(recordItem)

    menu.addItem(NSMenuItem.separator())

    let keepItem = NSMenuItem(
      title: "Keep in Menu Bar on Close",
      action: #selector(handleMenuBarToggleCloseToTrayClicked),
      keyEquivalent: ""
    )
    keepItem.target = self
    keepItem.state = closeToTrayEnabled ? .on : .off
    keepInMenuBarItem = keepItem
    menu.addItem(keepItem)

    menu.addItem(NSMenuItem.separator())

    let quitItem = NSMenuItem(
      title: "Quit SnipSnap",
      action: #selector(handleMenuBarQuitClicked),
      keyEquivalent: ""
    )
    quitItem.target = self
    menu.addItem(quitItem)
    return menu
  }

  private func installPersistentMenuBarItem() {
    if trayStatusItem != nil { return }
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    trayStatusItem = item
    trayMenu = buildTrayMenu()
    applyIdleMenuBarAppearance()
  }

  private func applyIdleMenuBarAppearance() {
    guard let item = trayStatusItem else { return }
    isRecordingStatusActive = false
    item.menu = trayMenu
    if let button = item.button {
      button.image = makeMenuBarIcon()
      button.title = ""
      button.toolTip = "SnipSnap"
      button.target = nil
      button.action = nil
    }
  }

  private func installMenuBarStatusItem() {
    installPersistentMenuBarItem()
    guard let item = trayStatusItem, let button = item.button else { return }
    isRecordingStatusActive = true
    item.menu = nil
    button.image = nil
    button.title = "● 00:00"
    button.target = self
    button.action = #selector(handleMenuBarStopClicked)
    button.toolTip = "SnipSnap Recording - Click to Stop"
  }

  private func updateMenuBarStatusItem(elapsedMs: Int, isPaused: Bool) {
    guard isRecordingStatusActive, let button = trayStatusItem?.button else { return }
    let secsTotal = max(0, elapsedMs / 1000)
    let prefix = isPaused ? "❚❚" : "●"
    button.title = String(format: "%@ %02d:%02d", prefix, secsTotal / 60, secsTotal % 60)
  }

  private func removeMenuBarStatusItem() {
    applyIdleMenuBarAppearance()
  }

  private func triggerMenuBarAction(_ action: String) {
    let send: () -> Void = { [weak self] in
      self?.channel?.invokeMethod("onGlobalHotKey", arguments: ["action": action])
    }
    if Thread.isMainThread {
      send()
    } else {
      DispatchQueue.main.async(execute: send)
    }
  }

  @objc private func handleMenuBarOpenClicked() {
    CapturePlugin.showMainWindow()
  }

  @objc private func handleMenuBarAreaSnipClicked() {
    triggerMenuBarAction("interactiveSnip")
  }

  // Gene - Dec, 26, 2026: forward menu bar Repeat Last Region click to Dart
  @objc private func menuBarRepeatLastRegion() {
    triggerMenuBarAction("repeatLastRegion")
  }

  @objc private func handleMenuBarFullScreenClicked() {
    triggerMenuBarAction("fullScreenSnip")
  }

  @objc private func handleMenuBarScrollingClicked() {
    triggerMenuBarAction("scrollingSnip")
  }

  @objc private func handleMenuBarRecordAreaClicked() {
    triggerMenuBarAction("recordArea")
  }

  @objc private func handleMenuBarToggleCloseToTrayClicked() {
    closeToTrayEnabled.toggle()
    UserDefaults.standard.set(closeToTrayEnabled, forKey: Self.closeToTrayDefaultsKey)
    keepInMenuBarItem?.state = closeToTrayEnabled ? .on : .off
  }

  @objc private func handleMenuBarQuitClicked() {
    isForceQuitting = true
    NSApp.terminate(nil)
  }

  // Gene - Nov, 13, 2026: Ignore duplicate stop clicks and send error dictionary when finalization fails so Dart always resets UI recording state.
  // Old implementation:
  // @objc private func handleMenuBarStopClicked() {
  //   stopNativeScreenRecording(cancel: false) { [weak self] info in
  //     self?.channel?.invokeMethod("onRecordingStopped", arguments: info)
  //   }
  // }
  @objc private func handleMenuBarStopClicked() {
    guard recordingSession != nil else { return }
    stopNativeScreenRecording(cancel: false) { [weak self] info in
      let payload = info ?? ["error": "Could not finalize screen recording"]
      self?.channel?.invokeMethod("onRecordingStopped", arguments: payload)
    }
  }

  private func showRecordingHud(for pointRect: CGRect, screenItem: NSScreen, fullScreen: Bool) {
    closeRecordingHudInternal()

    let primaryHeight = NSScreen.screens.first?.frame.height ?? screenItem.frame.height
    let screenFrame = screenItem.frame
    let appKitY = primaryHeight - (pointRect.origin.y + pointRect.height)
    let guideFrame = NSRect(x: pointRect.origin.x, y: appKitY, width: pointRect.width, height: pointRect.height)

    if !fullScreen {
      let guideWin = ScrollingGuideWindow(contentRect: guideFrame)
      guideWin.sharingType = .none
      self.recordingGuideWindow = guideWin
      guideWin.orderFrontRegardless()
    }

    let hudW: CGFloat = 410
    let hudH: CGFloat = 42
    var hudY: CGFloat
    let hudX: CGFloat
    if fullScreen {
      hudX = max(screenFrame.minX + 16, screenFrame.maxX - hudW - 24)
      hudY = screenFrame.minY + 28
    } else {
      hudY = guideFrame.minY - hudH - 10
      if hudY < screenFrame.minY + 12 {
        hudY = min(guideFrame.maxY + 10, screenFrame.maxY - hudH - 12)
      }
      hudX = max(screenFrame.minX + 10, min(guideFrame.midX - hudW / 2, screenFrame.maxX - hudW - 10))
    }

    let hudWin = RecordingHudWindow(
      contentRect: NSRect(x: hudX, y: hudY, width: hudW, height: hudH),
      onTogglePause: { [weak self] in
        guard let self = self, let session = self.recordingSession else { return }
        if session.isPaused {
          session.resume()
        } else {
          session.pause()
        }
        self.updateRecordingHudState()
        self.channel?.invokeMethod("onRecordingStateChanged", arguments: ["isPaused": session.isPaused])
      },
      // Gene - Nov, 13, 2026: Ignore duplicate HUD Stop clicks and forward an error payload when info is nil.
      // Old implementation:
      // onStop: { [weak self] in
      //   guard let self = self else { return }
      //   self.stopNativeScreenRecording(cancel: false) { info in
      //     self.channel?.invokeMethod("onRecordingStopped", arguments: info)
      //   }
      // },
      onStop: { [weak self] in
        guard let self = self, self.recordingSession != nil else { return }
        self.stopNativeScreenRecording(cancel: false) { info in
          let payload = info ?? ["error": "Could not finalize screen recording"]
          self.channel?.invokeMethod("onRecordingStopped", arguments: payload)
        }
      },
      onRestart: { [weak self] in
        guard let self = self else { return }
        self.stopNativeScreenRecording(cancel: true, restoreWindow: false) { _ in
          self.channel?.invokeMethod("onRecordingRestartRequested", arguments: nil)
        }
      },
      onToggleMicMute: { [weak self] in
        guard let self = self, let session = self.recordingSession else { return }
        let nextMuted = !session.isMicrophoneMuted
        session.setMicrophoneMuted(nextMuted)
        self.updateRecordingHudState()
        self.channel?.invokeMethod("onRecordingMicMutedChanged", arguments: ["isMuted": nextMuted])
      },
      onCancel: { [weak self] in
        guard let self = self else { return }
        self.stopNativeScreenRecording(cancel: true) { _ in
          self.channel?.invokeMethod("onRecordingCancelled", arguments: nil)
        }
      }
    )
    hudWin.sharingType = .none
    self.recordingHudWindow = hudWin
    hudWin.orderFrontRegardless()
    self.updateRecordingHudState()
  }

  private func updateRecordingHudState() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, let session = self.recordingSession else { return }
      if let hudView = self.recordingHudWindow?.contentView as? RecordingHudView {
        hudView.update(
          elapsedMs: session.currentElapsedMs(),
          isPaused: session.isPaused,
          isMicEnabled: session.recordAudio,
          isMicMuted: session.isMicrophoneMuted
        )
      }
      self.updateMenuBarStatusItem(elapsedMs: session.currentElapsedMs(), isPaused: session.isPaused)
    }
  }

  private func closeWebcamPreviewPanelInternal() {
    let closeBlock = { [weak self] in
      guard let self = self else { return }
      self.webcamPreviewPanel?.closeAndDetach()
      self.webcamPreviewPanel = nil
    }
    if Thread.isMainThread {
      closeBlock()
    } else {
      DispatchQueue.main.async(execute: closeBlock)
    }
  }

  private func closeRecordingHudInternal() {
    cancelCountdownInternal()
    closeWebcamPreviewPanelInternal()
    clickHighlightWindow?.stopMonitoring()
    clickHighlightWindow?.orderOut(nil)
    clickHighlightWindow = nil
    recordingGuideWindow?.orderOut(nil)
    recordingGuideWindow = nil
    recordingHudWindow?.orderOut(nil)
    recordingHudWindow = nil
    removeMenuBarStatusItem()
  }

  // Gene - Nov, 13, 2026: Retain session strongly in stoppingSession across async AVAssetWriter teardown so ARC never deallocates it before finishWriting runs.
  // Old implementation:
  // private func stopNativeScreenRecording(
  //   cancel: Bool,
  //   restoreWindow: Bool = true,
  //   result: @escaping FlutterResult
  // ) {
  //   DispatchQueue.main.async { [weak self] in
  //     guard let self = self else { return }
  //     self.closeRecordingHudInternal()
  //     guard let session = self.recordingSession else {
  //       if restoreWindow {
  //         self.restoreMainWindowIfHidden()
  //       }
  //       result(nil)
  //       return
  //     }
  //     self.recordingSession = nil
  //     session.stop(cancel: cancel) { info in
  //       DispatchQueue.main.async {
  //         if restoreWindow {
  //           self.restoreMainWindowIfHidden()
  //         }
  //         result(info)
  //       }
  //     }
  //   }
  // }
  // Gene - Dec, 26, 2026: stop companion webcam recorder alongside screen session and attach webcamPath when written
  // private func stopNativeScreenRecording(
  //   cancel: Bool,
  //   restoreWindow: Bool = true,
  //   result: @escaping FlutterResult
  // ) {
  //   DispatchQueue.main.async { [weak self] in
  //     guard let self = self else { return }
  //     self.closeRecordingHudInternal()
  //     guard let session = self.recordingSession else {
  //       if self.stoppingSession == nil && restoreWindow {
  //         self.restoreMainWindowIfHidden()
  //       }
  //       result(nil)
  //       return
  //     }
  //     self.recordingSession = nil
  //     self.stoppingSession = session
  //     session.stop(cancel: cancel) { [weak self] info in
  //       DispatchQueue.main.async {
  //         if let strongSelf = self {
  //           if strongSelf.stoppingSession === session {
  //             strongSelf.stoppingSession = nil
  //           }
  //           if restoreWindow {
  //             strongSelf.restoreMainWindowIfHidden()
  //           }
  //         }
  //         result(info)
  //       }
  //     }
  //   }
  // }
  private func stopNativeScreenRecording(
    cancel: Bool,
    restoreWindow: Bool = true,
    result: @escaping FlutterResult
  ) {
    let resultBox = UncheckedSendableBox(value: result)
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.closeRecordingHudInternal()
      let activeWebcam = self.webcamRecorder
      self.webcamRecorder = nil

      guard let session = self.recordingSession else {
        if let strayWebcam = activeWebcam {
          strayWebcam.stop(cancel: true) { _ in }
        }
        if self.stoppingSession == nil && restoreWindow {
          self.restoreMainWindowIfHidden()
        }
        resultBox.value(nil)
        return
      }
      self.recordingSession = nil
      self.stoppingSession = session

      guard let camRecorder = activeWebcam else {
        session.stop(cancel: cancel) { [weak self] info in
          DispatchQueue.main.async {
            if let strongSelf = self {
              if strongSelf.stoppingSession === session {
                strongSelf.stoppingSession = nil
              }
              if restoreWindow {
                strongSelf.restoreMainWindowIfHidden()
              }
            }
            resultBox.value(info)
          }
        }
        return
      }

      let holder = StopRecordingResultHolder()
      let group = DispatchGroup()

      group.enter()
      session.stop(cancel: cancel) { info in
        holder.setScreenInfo(info)
        group.leave()
      }

      group.enter()
      camRecorder.stop(cancel: cancel) { camPath in
        holder.setWebcamPath(camPath)
        group.leave()
      }

      group.notify(queue: .main) { [weak self] in
        if let strongSelf = self {
          if strongSelf.stoppingSession === session {
            strongSelf.stoppingSession = nil
          }
          if restoreWindow {
            strongSelf.restoreMainWindowIfHidden()
          }
        }
        let (screenInfo, camPath) = holder.snapshot()
        if !cancel, var info = screenInfo {
          if let camPath = camPath, !camPath.isEmpty {
            info["webcamPath"] = camPath
          }
          resultBox.value(info)
        } else {
          if let camPath = camPath, !camPath.isEmpty {
            try? FileManager.default.removeItem(atPath: camPath)
          }
          resultBox.value(screenInfo)
        }
      }
    }
  }

  private func extractFrameFromVideo(
    videoPath: String,
    timestampMs: Int64,
    targetPath: String,
    result: @escaping FlutterResult
  ) {
    DispatchQueue.global(qos: .userInitiated).async {
      let asset = AVURLAsset(url: URL(fileURLWithPath: videoPath))
      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.requestedTimeToleranceBefore = .zero
      generator.requestedTimeToleranceAfter = .zero
      let time = CMTime(value: max(0, timestampMs), timescale: 1000)
      do {
        let cgImage = try generator.copyCGImage(at: time, actualTime: nil)
        let ok = self.saveImage(cgImage, toPath: targetPath)
        DispatchQueue.main.async {
          result(ok ? targetPath : nil)
        }
      } catch {
        DispatchQueue.main.async {
          result(nil)
        }
      }
    }
  }

  private func trimVideoFile(
    videoPath: String,
    startMs: Int64,
    endMs: Int64,
    targetPath: String,
    result: @escaping FlutterResult
  ) {
    let inputURL = URL(fileURLWithPath: videoPath)
    let outputURL = URL(fileURLWithPath: targetPath)
    try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: outputURL)

    let asset = AVURLAsset(url: inputURL)
    guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
      result(nil)
      return
    }
    exportSession.outputURL = outputURL
    exportSession.outputFileType = .mp4
    let startTime = CMTime(value: max(0, startMs), timescale: 1000)
    let endTime = CMTime(value: max(startMs + 100, endMs), timescale: 1000)
    exportSession.timeRange = CMTimeRangeFromTimeToTime(start: startTime, end: endTime)

    exportSession.exportAsynchronously {
      DispatchQueue.main.async {
        if exportSession.status == .completed {
          result(targetPath)
        } else {
          result(nil)
        }
      }
    }
  }

  // Gene - Nov, 13, 2026: Replaced deprecated synchronous AVAsset/AVAssetTrack property accesses with async asset.load(...) / loadTracks(...) APIs (macOS 13.0+).
  // Old implementation:
  // private func cutVideoFile(
  //   videoPath: String,
  //   cutStartMs: Int64,
  //   cutEndMs: Int64,
  //   targetPath: String,
  //   result: @escaping FlutterResult
  // ) {
  //   let inputURL = URL(fileURLWithPath: videoPath)
  //   let outputURL = URL(fileURLWithPath: targetPath)
  //   try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
  //   try? FileManager.default.removeItem(at: outputURL)
  //
  //   let asset = AVURLAsset(url: inputURL)
  //   let totalDuration = asset.duration
  //   let totalMs = Int64((CMTimeGetSeconds(totalDuration) * 1000.0).rounded())
  //   let clampedStart = max(Int64(0), min(cutStartMs, totalMs))
  //   let clampedEnd = max(clampedStart, min(cutEndMs, totalMs))
  //
  //   let composition = AVMutableComposition()
  //   guard let videoTrack = asset.tracks(withMediaType: .video).first,
  //         let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
  //   else {
  //     result(nil)
  //     return
  //   }
  //   compVideo.preferredTransform = videoTrack.preferredTransform
  //
  //   let compAudio = asset.tracks(withMediaType: .audio).first.flatMap { _ in
  //     composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
  //   }
  //
  //   var cursorTime = CMTime.zero
  //   if clampedStart > 20 {
  //     let headRange = CMTimeRange(start: .zero, duration: CMTime(value: clampedStart, timescale: 1000))
  //     try? compVideo.insertTimeRange(headRange, of: videoTrack, at: cursorTime)
  //     if let srcAudio = asset.tracks(withMediaType: .audio).first, let dstAudio = compAudio {
  //       try? dstAudio.insertTimeRange(headRange, of: srcAudio, at: cursorTime)
  //     }
  //     cursorTime = CMTimeAdd(cursorTime, headRange.duration)
  //   }
  //
  //   if totalMs - clampedEnd > 20 {
  //     let tailStart = CMTime(value: clampedEnd, timescale: 1000)
  //     let tailRange = CMTimeRange(start: tailStart, duration: CMTimeSubtract(totalDuration, tailStart))
  //     try? compVideo.insertTimeRange(tailRange, of: videoTrack, at: cursorTime)
  //     if let srcAudio = asset.tracks(withMediaType: .audio).first, let dstAudio = compAudio {
  //       try? dstAudio.insertTimeRange(tailRange, of: srcAudio, at: cursorTime)
  //     }
  //     cursorTime = CMTimeAdd(cursorTime, tailRange.duration)
  //   }
  //
  //   let outDurationMs = Int((CMTimeGetSeconds(cursorTime) * 1000.0).rounded())
  //   guard outDurationMs >= 100,
  //         let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
  //   else {
  //     result(nil)
  //     return
  //   }
  //   exportSession.outputURL = outputURL
  //   exportSession.outputFileType = .mp4
  //   exportSession.exportAsynchronously {
  //     DispatchQueue.main.async {
  //       if exportSession.status == .completed {
  //         result(["filePath": targetPath, "durationMs": outDurationMs])
  //       } else {
  //         result(nil)
  //       }
  //     }
  //   }
  // }
  private func cutVideoFile(
    videoPath: String,
    cutStartMs: Int64,
    cutEndMs: Int64,
    targetPath: String,
    result: @escaping FlutterResult
  ) {
    let inputURL = URL(fileURLWithPath: videoPath)
    let outputURL = URL(fileURLWithPath: targetPath)
    try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: outputURL)

    Task {
      do {
        let asset = AVURLAsset(url: inputURL)
        let totalDuration = try await asset.load(.duration)
        let totalMs = Int64((CMTimeGetSeconds(totalDuration) * 1000.0).rounded())
        let clampedStart = max(Int64(0), min(cutStartMs, totalMs))
        let clampedEnd = max(clampedStart, min(cutEndMs, totalMs))

        let composition = AVMutableComposition()
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first,
              let compVideo = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else {
          DispatchQueue.main.async { result(nil) }
          return
        }
        compVideo.preferredTransform = try await videoTrack.load(.preferredTransform)

        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let srcAudio = audioTracks.first
        let compAudio = srcAudio != nil
          ? composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
          : nil

        var cursorTime = CMTime.zero
        if clampedStart > 20 {
          let headRange = CMTimeRange(start: .zero, duration: CMTime(value: clampedStart, timescale: 1000))
          try? compVideo.insertTimeRange(headRange, of: videoTrack, at: cursorTime)
          if let sAudio = srcAudio, let dstAudio = compAudio {
            try? dstAudio.insertTimeRange(headRange, of: sAudio, at: cursorTime)
          }
          cursorTime = CMTimeAdd(cursorTime, headRange.duration)
        }

        if totalMs - clampedEnd > 20 {
          let tailStart = CMTime(value: clampedEnd, timescale: 1000)
          let tailRange = CMTimeRange(start: tailStart, duration: CMTimeSubtract(totalDuration, tailStart))
          try? compVideo.insertTimeRange(tailRange, of: videoTrack, at: cursorTime)
          if let sAudio = srcAudio, let dstAudio = compAudio {
            try? dstAudio.insertTimeRange(tailRange, of: sAudio, at: cursorTime)
          }
          cursorTime = CMTimeAdd(cursorTime, tailRange.duration)
        }

        let outDurationMs = Int((CMTimeGetSeconds(cursorTime) * 1000.0).rounded())
        guard outDurationMs >= 100,
              let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
        else {
          DispatchQueue.main.async { result(nil) }
          return
        }
        exportSession.outputURL = outputURL
        exportSession.outputFileType = .mp4
        // Gene - Nov, 13, 2026: Wrap AVAssetExportSession in UncheckedSendableBox so the @Sendable completion closure compiles without Sendable capture warnings.
        // Old implementation:
        // exportSession.exportAsynchronously {
        //   DispatchQueue.main.async {
        //     if exportSession.status == .completed {
        //       result(["filePath": targetPath, "durationMs": outDurationMs])
        //     } else {
        //       result(nil)
        //     }
        //   }
        // }
        let exportBox = UncheckedSendableBox(value: exportSession)
        exportBox.value.exportAsynchronously {
          DispatchQueue.main.async {
            if exportBox.value.status == .completed {
              result(["filePath": targetPath, "durationMs": outDurationMs])
            } else {
              result(nil)
            }
          }
        }
      } catch {
        DispatchQueue.main.async { result(nil) }
      }
    }
  }

  private func exportVideoAsGif(
    videoPath: String,
    targetPath: String,
    startMs: Int64,
    endMs: Int64,
    fps: Int,
    maxWidth: Int,
    result: @escaping FlutterResult
  ) {
    // Gene - Nov, 13, 2026: Load asset duration via async try await asset.load(.duration) before dispatching synchronous CGImage extraction on a background GCD queue.
    // Old implementation:
    // DispatchQueue.global(qos: .userInitiated).async {
    //   let inputURL = URL(fileURLWithPath: videoPath)
    //   let outputURL = URL(fileURLWithPath: targetPath)
    //   try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    //   try? FileManager.default.removeItem(at: outputURL)
    //
    //   let asset = AVURLAsset(url: inputURL)
    //   let durationTotalMs = Int64((CMTimeGetSeconds(asset.duration) * 1000.0).rounded())
    Task {
      let inputURL = URL(fileURLWithPath: videoPath)
      let asset = AVURLAsset(url: inputURL)
      guard let loadedDuration = try? await asset.load(.duration) else {
        DispatchQueue.main.async { result(nil) }
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let outputURL = URL(fileURLWithPath: targetPath)
        try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: outputURL)

        let durationTotalMs = Int64((CMTimeGetSeconds(loadedDuration) * 1000.0).rounded())
        let effectiveStart = max(Int64(0), startMs)
        let effectiveEnd = min(durationTotalMs, endMs > effectiveStart ? endMs : durationTotalMs)
        let spanMs = max(Int64(100), effectiveEnd - effectiveStart)
        let clampedFps = max(5, min(25, fps))
        let stepMs = max(Int64(40), Int64(1000 / clampedFps))
        let frameCount = min(300, max(1, Int(spanMs / stepMs) + 1))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(value: stepMs / 2, timescale: 1000)
        generator.requestedTimeToleranceAfter = CMTime(value: stepMs / 2, timescale: 1000)
        if maxWidth > 0 {
          generator.maximumSize = CGSize(width: CGFloat(maxWidth), height: CGFloat(maxWidth))
        } else {
          generator.maximumSize = CGSize(width: 1280, height: 1280)
        }

        guard let dest = CGImageDestinationCreateWithURL(
          outputURL as CFURL,
          UTType.gif.identifier as CFString,
          frameCount,
          nil
        ) else {
          DispatchQueue.main.async { result(nil) }
          return
        }

        let fileProps: [String: Any] = [
          kCGImagePropertyGIFDictionary as String: [
            kCGImagePropertyGIFLoopCount as String: 0
          ]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)

        let delaySeconds = Double(stepMs) / 1000.0
        let frameProps: [String: Any] = [
          kCGImagePropertyGIFDictionary as String: [
            kCGImagePropertyGIFDelayTime as String: delaySeconds,
            kCGImagePropertyGIFUnclampedDelayTime as String: delaySeconds
          ]
        ]

        var added = 0
        for idx in 0..<frameCount {
          let ts = min(effectiveEnd, effectiveStart + Int64(idx) * stepMs)
          let cm = CMTime(value: ts, timescale: 1000)
          if let frameImg = try? generator.copyCGImage(at: cm, actualTime: nil) {
            CGImageDestinationAddImage(dest, frameImg, frameProps as CFDictionary)
            added += 1
          }
        }

        let finalized = added > 0 && CGImageDestinationFinalize(dest)
        DispatchQueue.main.async {
          result(finalized ? targetPath : nil)
        }
      }
    }
  }

  // Gene - Dec, 26, 2026: launch Phase 3A VideoStudioExporter on background queue with main-thread progress forwarding
  private func startStudioExport(
    recipe: StudioExportRecipe,
    asGif: Bool,
    result: @escaping FlutterResult
  ) {
    studioExporter?.cancel()
    let exporter = VideoStudioExporter(
      recipe: recipe,
      onProgress: { [weak self] progress in
        DispatchQueue.main.async {
          self?.channel?.invokeMethod("onStudioExportProgress", arguments: [
            "progress": progress
          ])
        }
      }
    )
    studioExporter = exporter

    // Gene - Dec, 26, 2026: wrap weak self and FlutterResult for strict Sendable compliance
    // let finish: @Sendable (String?) -> Void = { [weak self] outputPath in
    //   DispatchQueue.main.async {
    //     if let strongSelf = self, strongSelf.studioExporter === exporter {
    //       strongSelf.studioExporter = nil
    //     }
    //     result(outputPath)
    //   }
    // }
    let pluginBox = WeakSendableBox(self)
    let resultBox = UncheckedSendableBox(value: result)
    let finish: @Sendable (String?) -> Void = { outputPath in
      DispatchQueue.main.async {
        if let strongSelf = pluginBox.value, strongSelf.studioExporter === exporter {
          strongSelf.studioExporter = nil
        }
        resultBox.value(outputPath)
      }
    }
    if asGif {
      exporter.exportGif(completion: finish)
    } else {
      exporter.exportVideo(completion: finish)
    }
  }

  private func createNativeVideoPlayer(videoPath: String, result: @escaping FlutterResult) {
    guard let registry = textureRegistry else {
      result(nil)
      return
    }
    let player = MacVideoTexturePlayer(
      videoPath: videoPath,
      registry: registry,
      onProgress: { [weak self] tid, posMs, playing in
        DispatchQueue.main.async {
          self?.channel?.invokeMethod("onVideoPlayerProgress", arguments: [
            "textureId": tid,
            "positionMs": posMs,
            "isPlaying": playing
          ])
        }
      },
      onCompleted: { [weak self] tid in
        DispatchQueue.main.async {
          self?.channel?.invokeMethod("onVideoPlayerCompleted", arguments: [
            "textureId": tid
          ])
        }
      }
    )
    player.prepare { [weak self] info in
      DispatchQueue.main.async {
        guard let strongSelf = self, let readyInfo = info else {
          player.dispose()
          result(nil)
          return
        }
        strongSelf.videoPlayers[player.textureId] = player
        result(readyInfo)
      }
    }
  }

  // Gene - Nov, 20, 2026: Added saveImageFast using ImageIO CGImageDestinationCreateWithURL (3-5x faster than NSBitmapImageRep PNG representation and safe on background threads).
  // Gene - Nov, 24, 2026: Ensure parent capture directory exists before creating destination URL (paired with cached CaptureService directory).
  private func saveImageFast(_ image: CGImage, toPath path: String) -> Bool {
    let url = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    guard let dest = CGImageDestinationCreateWithURL(
      url as CFURL,
      UTType.png.identifier as CFString,
      1,
      nil
    ) else {
      return saveImage(image, toPath: path)
    }
    CGImageDestinationAddImage(dest, image, nil)
    return CGImageDestinationFinalize(dest)
  }

  private func saveImage(_ image: CGImage, toPath path: String) -> Bool {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
      return false
    }
    let url = URL(fileURLWithPath: path)
    do {
      try data.write(to: url, options: .atomic)
      return true
    } catch {
      return false
    }
  }

  // Gene - Dec, 20, 2026: spawn and track floating always-on-top pin panels
  private func createPinnedPanel(pngData: Data, title: String?) -> String? {
    guard
      let source = CGImageSourceCreateWithData(pngData as CFData, nil),
      let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil),
      cgImage.width > 0,
      cgImage.height > 0
    else {
      return nil
    }

    let screen = resolveMainWindow()?.screen ?? NSScreen.main ?? NSScreen.screens.first
    let scale = max(1.0, screen?.backingScaleFactor ?? 2.0)
    var initialW = CGFloat(cgImage.width) / scale
    var initialH = CGFloat(cgImage.height) / scale
    let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    let maxW = visible.width * 0.7
    let maxH = visible.height * 0.7
    let minSide = min(initialW, initialH)
    if minSide > 0 && minSide < 120 {
      let upScale = 120.0 / minSide
      initialW *= upScale
      initialH *= upScale
    }
    if initialW > maxW || initialH > maxH {
      let downScale = min(maxW / initialW, maxH / initialH)
      initialW *= downScale
      initialH *= downScale
    }

    let offset = CGFloat((pinnedPanels.count % 8) * 24)
    var originX = visible.midX - (initialW / 2.0) + offset
    var originY = visible.midY - (initialH / 2.0) - offset
    originX = max(visible.minX, min(originX, visible.maxX - initialW))
    originY = max(visible.minY, min(originY, visible.maxY - initialH))

    let rect = NSRect(x: originX.rounded(), y: originY.rounded(), width: initialW.rounded(), height: initialH.rounded())
    let nsImage = NSImage(cgImage: cgImage, size: rect.size)
    let pinId = "pin_\(nextPinId)"
    nextPinId += 1

    let panel = PinnedImagePanel(
      pinId: pinId,
      image: nsImage,
      pngData: pngData,
      contentRect: rect,
      naturalSize: rect.size,
      title: title
    )
    panel.onClose = { [weak self] id in
      self?.pinnedPanels.removeValue(forKey: id)
    }
    panel.onCloseAll = { [weak self] in
      _ = self?.closeAllPinnedPanels()
    }
    panel.hasMultiplePins = { [weak self] in
      (self?.pinnedPanels.count ?? 0) > 1
    }

    pinnedPanels[pinId] = panel
    panel.orderFrontRegardless()
    return pinId
  }

  private func closeAllPinnedPanels() -> Int {
    let panels = Array(pinnedPanels.values)
    pinnedPanels.removeAll()
    for panel in panels {
      panel.closeWithoutCallback()
    }
    return panels.count
  }
}

// MARK: - Capture Overlay Window

/// A non-activating panel, not a window — and that distinction is the whole
/// fix for capture over a full-screen app.
///
/// A full-screen app owns its own Space. When a regular `NSWindow` is ordered
/// front while that Space is active, the window server places it on *its own
/// app's* Space instead, so the overlay was never on screen at all: every
/// level from `.screenSaver` to the shielding level, with and without
/// activation, landed on the desktop behind Chrome or Android Studio. Measured
/// directly — seven `NSWindow` variants, all off the active Space, none
/// receiving a click. An `NSPanel` with `.nonactivatingPanel` is what the
/// screenshot tools that do work over full-screen apps use, and every variant
/// of it passed the same test: on screen, on the active Space, key, click
/// delivered. Nothing else about the configuration mattered.
private class CaptureOverlayWindow: NSPanel {
  // Gene - Oct, 27, 2026: Added onPanoramicCapture parameter to CaptureOverlayWindow.
  // Old implementation:
  // init(
  //   screen: NSScreen,
  //   screenImage: CGImage?,
  //   onCapture: @escaping (CGImage?) -> Void,
  //   onCancel: @escaping () -> Void
  // ) {
  //   super.init(
  //     contentRect: screen.frame,
  //     styleMask: [.borderless, .nonactivatingPanel],
  //     backing: .buffered,
  //     defer: false
  //   )
  //
  //   self.isOpaque = false
  //   self.backgroundColor = .clear
  //   self.level = .screenSaver
  //   self.hasShadow = false
  //   self.ignoresMouseEvents = false
  //   self.acceptsMouseMovedEvents = true
  //   self.hidesOnDeactivate = false
  //   self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
  //
  //   let view = CaptureOverlayView(
  //     frame: NSRect(origin: .zero, size: screen.frame.size),
  //     screenImage: screenImage,
  //     scaleFactor: screen.backingScaleFactor,
  //     onCapture: onCapture,
  //     onCancel: onCancel
  //   )
  //   self.contentView = view
  // }
  // Gene - Nov, 08, 2026: Added initialMode and onRecordCapture parameters to CaptureOverlayWindow.
  // Gene - Nov, 13, 2026: Added initialRecordOptions, updated onRecordCapture to pass OverlayRecordOptions, and added stopOverlayResources().
  /*
  init(
    screen: NSScreen,
    screenImage: CGImage?,
    initialMode: String = "capture",
    onCapture: @escaping (CGImage?) -> Void,
    onPanoramicCapture: ((NSRect) -> Void)? = nil,
    onRecordCapture: ((NSRect) -> Void)? = nil,
    onCancel: @escaping () -> Void
  ) {
    super.init(
      contentRect: screen.frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )

    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .screenSaver
    self.hasShadow = false
    self.ignoresMouseEvents = false
    self.acceptsMouseMovedEvents = true
    self.hidesOnDeactivate = false
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    let view = CaptureOverlayView(
      frame: NSRect(origin: .zero, size: screen.frame.size),
      screenImage: screenImage,
      scaleFactor: screen.backingScaleFactor,
      initialMode: initialMode,
      onCapture: onCapture,
      onPanoramicCapture: onPanoramicCapture,
      onRecordCapture: onRecordCapture,
      onCancel: onCancel
    )
    self.contentView = view
  }
  */
  // Gene - Nov, 13, 2026: Forward onActivateScreen callback to CaptureOverlayView and expose clearOverlaySelection for multi-monitor coordination.
  // Old implementation:
  // init(
  //   screen: NSScreen,
  //   screenImage: CGImage?,
  //   initialMode: String = "capture",
  //   initialRecordOptions: OverlayRecordOptions = OverlayRecordOptions(),
  //   onCapture: @escaping (CGImage?) -> Void,
  //   onPanoramicCapture: ((NSRect) -> Void)? = nil,
  //   onRecordCapture: ((NSRect, OverlayRecordOptions) -> Void)? = nil,
  //   onCancel: @escaping () -> Void
  // ) {
  //   super.init(
  //     contentRect: screen.frame,
  //     styleMask: [.borderless, .nonactivatingPanel],
  //     backing: .buffered,
  //     defer: false
  //   )
  //
  //   self.isOpaque = false
  //   self.backgroundColor = .clear
  //   self.level = .screenSaver
  //   self.hasShadow = false
  //   self.ignoresMouseEvents = false
  //   self.acceptsMouseMovedEvents = true
  //   self.hidesOnDeactivate = false
  //   self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
  //
  //   let view = CaptureOverlayView(
  //     frame: NSRect(origin: .zero, size: screen.frame.size),
  //     screenImage: screenImage,
  //     scaleFactor: screen.backingScaleFactor,
  //     initialMode: initialMode,
  //     initialRecordOptions: initialRecordOptions,
  //     onCapture: onCapture,
  //     onPanoramicCapture: onPanoramicCapture,
  //     onRecordCapture: onRecordCapture,
  //     onCancel: onCancel
  //   )
  //   self.contentView = view
  //   self.setFrame(screen.frame, display: true)
  // }
  // Gene - Dec, 26, 2026: pass selected NSRect with CGImage in onCapture
  // Old implementation:
  // init(
  //   screen: NSScreen,
  //   screenImage: CGImage?,
  //   initialMode: String = "capture",
  //   initialRecordOptions: OverlayRecordOptions = OverlayRecordOptions(),
  //   onActivateScreen: ((NSWindow) -> Void)? = nil,
  //   onCapture: @escaping (CGImage?) -> Void,
  //   onPanoramicCapture: ((NSRect) -> Void)? = nil,
  //   onRecordCapture: ((NSRect, OverlayRecordOptions) -> Void)? = nil,
  //   onCancel: @escaping () -> Void
  // )
  init(
    screen: NSScreen,
    screenImage: CGImage?,
    initialMode: String = "capture",
    initialRecordOptions: OverlayRecordOptions = OverlayRecordOptions(),
    // Gene - Nov, 24, 2026: Pass active NSWindow reference to onActivateScreen instead of void closure.
    // onActivateScreen: (() -> Void)? = nil,
    onActivateScreen: ((NSWindow) -> Void)? = nil,
    onCapture: @escaping (CGImage?, NSRect?) -> Void,
    onPanoramicCapture: ((NSRect) -> Void)? = nil,
    onRecordCapture: ((NSRect, OverlayRecordOptions) -> Void)? = nil,
    onCancel: @escaping () -> Void
  ) {
    super.init(
      contentRect: screen.frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )

    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .screenSaver
    self.hasShadow = false
    self.ignoresMouseEvents = false
    self.acceptsMouseMovedEvents = true
    // Not `isFloatingPanel`: that convenience silently resets `level` to
    // `.floating`, undoing the line above.
    // A panel hides itself when its app deactivates by default. This one must
    // outlive that: the app is *not* activated to show it, precisely so the
    // user's full-screen Space stays where it is.
    self.hidesOnDeactivate = false
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    let view = CaptureOverlayView(
      frame: NSRect(origin: .zero, size: screen.frame.size),
      screenImage: screenImage,
      scaleFactor: screen.backingScaleFactor,
      initialMode: initialMode,
      initialRecordOptions: initialRecordOptions,
      onActivateScreen: onActivateScreen,
      onCapture: onCapture,
      onPanoramicCapture: onPanoramicCapture,
      onRecordCapture: onRecordCapture,
      onCancel: onCancel
    )
    self.contentView = view
    // Gene - Nov, 13, 2026: Ensure borderless overlay stays on the exact target screen without AppKit constraining its frame to the main display.
    self.setFrame(screen.frame, display: true)
  }

  func clearOverlaySelection() {
    (contentView as? CaptureOverlayView)?.resetSelectionToIdle()
  }

  // Gene - Nov, 13, 2026: Bypass AppKit constrainFrameRect so panels on secondary monitors never snap onto the primary screen.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  func stopOverlayResources() {
    (contentView as? CaptureOverlayView)?.stopMicMonitor()
  }

  // Key but never main: key is what routes the cancel keys here, and a
  // non-activating panel can take it without the app becoming active. Main
  // would drag the rest of the app — and its Space — along with it.
  override var canBecomeKey: Bool {
    return true
  }

  override var canBecomeMain: Bool {
    return false
  }
}

// Gene - Nov, 13, 2026: Live RMS microphone meter feed for the Snagit pre-recording toolbar.
private final class OverlayMicLevelMonitor: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
  private let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "com.snipsnap.overlay.micmeter", qos: .utility)
  private let onLevel: (CGFloat) -> Void
  private var lastEmitNs: UInt64 = 0
  private var isStopped = false

  init?(deviceId: String?, onLevel: @escaping (CGFloat) -> Void) {
    self.onLevel = onLevel
    super.init()

    let status = AVCaptureDevice.authorizationStatus(for: .audio)
    guard status == .authorized else { return nil }

    let device: AVCaptureDevice?
    if let devId = deviceId, !devId.isEmpty {
      device = AVCaptureDevice(uniqueID: devId) ?? AVCaptureDevice.default(for: .audio)
    } else {
      device = AVCaptureDevice.default(for: .audio)
    }
    guard let audioDev = device,
          let input = try? AVCaptureDeviceInput(device: audioDev),
          session.canAddInput(input)
    else {
      return nil
    }
    session.addInput(input)

    let output = AVCaptureAudioDataOutput()
    output.setSampleBufferDelegate(self, queue: queue)
    guard session.canAddOutput(output) else { return nil }
    session.addOutput(output)

    queue.async { [weak self] in
      self?.session.startRunning()
    }
  }

  func stop() {
    isStopped = true
    let capSession = session
    queue.async {
      if capSession.isRunning {
        capSession.stopRunning()
      }
    }
  }

  deinit {
    stop()
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard !isStopped else { return }
    let nowNs = DispatchTime.now().uptimeNanoseconds
    if nowNs - lastEmitNs < 66_000_000 { return } // ~15Hz
    lastEmitNs = nowNs

    guard let blockBuf = CMSampleBufferGetDataBuffer(sampleBuffer),
          let fmtDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
          let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmtDesc)?.pointee
    else {
      return
    }

    var totalLen: Int = 0
    var dataPtr: UnsafeMutablePointer<Int8>?
    let res = CMBlockBufferGetDataPointer(blockBuf, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLen, dataPointerOut: &dataPtr)
    guard res == noErr, let rawPtr = dataPtr, totalLen > 0 else { return }

    var sumSq: Double = 0
    var sampleCount = 0
    let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
    if isFloat && asbd.mBitsPerChannel == 32 {
      let count = totalLen / MemoryLayout<Float>.size
      let step = max(1, count / 128)
      rawPtr.withMemoryRebound(to: Float.self, capacity: count) { fBuf in
        var idx = 0
        while idx < count {
          let v = Double(fBuf[idx])
          sumSq += v * v
          sampleCount += 1
          idx += step
        }
      }
    } else if asbd.mBitsPerChannel == 16 {
      let count = totalLen / MemoryLayout<Int16>.size
      let step = max(1, count / 128)
      rawPtr.withMemoryRebound(to: Int16.self, capacity: count) { iBuf in
        var idx = 0
        while idx < count {
          let v = Double(iBuf[idx]) / 32768.0
          sumSq += v * v
          sampleCount += 1
          idx += step
        }
      }
    }

    guard sampleCount > 0 else { return }
    let rms = sqrt(sumSq / Double(sampleCount))
    let normalized = CGFloat(min(1.0, max(0.0, rms * 5.0)))
    DispatchQueue.main.async { [weak self] in
      guard let strongSelf = self, !strongSelf.isStopped else { return }
      strongSelf.onLevel(normalized)
    }
  }
}

// MARK: - Capture Overlay View

/// Which part of a settled selection a press landed on.
private enum SelectionGrip {
  case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
  case body
}

/// What the overlay is currently doing.
private enum OverlayMode {
  /// Nothing selected yet — drag to draw one.
  case idle
  /// Rubber-banding a new selection.
  case drawing
  /// A selection exists and is waiting to be confirmed. Nothing has been
  /// captured yet, and this is the state the overlay sits in indefinitely.
  case adjusting
  /// Sliding the whole selection.
  case moving
  /// Dragging one grip.
  case resizing(SelectionGrip)
}

/// Full-screen capture overlay.
///
/// The capture used to fire on mouse-up, which meant the region you got was
/// whatever you happened to release on: no chance to nudge an edge, and no way
/// back except taking the shot again. Releasing now *settles* the selection
/// instead — it stays on screen with grips on every edge and corner, a Capture
/// button beside it, and nothing is grabbed until that button (or Return) is
/// pressed.
private class CaptureOverlayView: NSView {
  private let screenImage: CGImage?
  private let scaleFactor: CGFloat
  // Gene - Nov, 08, 2026: Added initialMode and onRecordCapture to support unified Capture + Record overlay.
  // Gene - Nov, 13, 2026: Added OverlayRecordOptions state, Snagit pre-recording toolbar hit rects, live mic level meter, mutable initialMode, and active-screen callback.
  // Old implementation:
  // private let initialMode: String
  private var initialMode: String
  // Gene - Nov, 24, 2026: Pass active NSWindow reference to onActivateScreen for pointer-safe multi-monitor clearing.
  // private let onActivateScreen: (() -> Void)?
  private let onActivateScreen: ((NSWindow) -> Void)?
  // Gene - Dec, 26, 2026: include selected rect in onCapture callback
  // private let onCapture: (CGImage?) -> Void
  private let onCapture: (CGImage?, NSRect?) -> Void
  // Gene - Oct, 27, 2026: Added onPanoramicCapture callback.
  private let onPanoramicCapture: ((NSRect) -> Void)?
  private let onRecordCapture: ((NSRect, OverlayRecordOptions) -> Void)?
  private let onCancel: () -> Void

  private var recordOptions: OverlayRecordOptions
  private var micLevel: CGFloat = 0.0
  private var micMonitor: OverlayMicLevelMonitor?

  private var mode: OverlayMode = .idle

  /// The live selection, in view coordinates. Present from the first drag
  /// onward; `mode` says whether it is being drawn, adjusted or moved.
  private var selection: NSRect?

  /// Pointer position and selection geometry when the current drag began, so
  /// moves and resizes are computed as deltas rather than accumulating error.
  private var dragOrigin: NSPoint = .zero
  private var selectionAtDragStart: NSRect = .zero

  /// Where the Capture button was last drawn, for hit testing. Recomputed on
  /// every draw because it tracks the selection around the screen.
  private var captureButtonRect: NSRect = .zero
  private var captureButtonHot = false

  // Gene - Oct, 27, 2026: Added panoramicButtonRect and hot tracking.
  private var panoramicButtonRect: NSRect = .zero
  private var panoramicButtonHot = false

  // Gene - Nov, 08, 2026: Added recordButtonRect and hot tracking for the Record button in the overlay.
  private var recordButtonRect: NSRect = .zero
  private var recordButtonHot = false

  /// Where the cancel control was last drawn. Escape and right-click already
  /// cancel, but neither announces itself — this is the visible way out.
  private var cancelButtonRect: NSRect = .zero
  private var cancelButtonHot = false

  // Gene - Nov, 13, 2026: Pre-recording Snagit toolbar & quick-preset rects and hover tracking.
  private var idleFullRect: NSRect = .zero
  private var idle1080Rect: NSRect = .zero
  private var idle720Rect: NSRect = .zero
  private var idleCancelRect: NSRect = .zero
  private var tbPresetFullRect: NSRect = .zero
  private var tbPreset1080Rect: NSRect = .zero
  private var tbPreset720Rect: NSRect = .zero
  private var tbFpsRect: NSRect = .zero
  private var tbMicRect: NSRect = .zero
  private var tbMicChevronRect: NSRect = .zero
  private var tbSysAudioRect: NSRect = .zero
  private var tbCursorRect: NSRect = .zero
  private var tbImageRect: NSRect = .zero
  private var hotChipKey: String = ""

  private let gripSize: CGFloat = 10
  private let minSelectionSide: CGFloat = 8

  // MARK: - Palette
  //
  // Coffee, not the stock system blue. The backdrop wash is warm rather than
  // neutral black, which reads as a tint over the desktop instead of a grey
  // veil — and because the selection itself is knocked clear, the region being
  // captured still shows its true colours.

  /// Roasted brown: selection outline, grip strokes, Capture button fill.
  private let coffee = NSColor(red: 0.435, green: 0.306, blue: 0.216, alpha: 1.0)
  /// Crema: the lighter warm tone the button lifts to on hover.
  private let crema = NSColor(red: 0.784, green: 0.635, blue: 0.478, alpha: 1.0)
  /// Crimson record accent for the Record pill button.
  private let crimson = NSColor(red: 0.76, green: 0.18, blue: 0.18, alpha: 1.0)
  /// Warm espresso wash over everything outside the selection.
  private let backdrop = NSColor(red: 0.13, green: 0.09, blue: 0.06, alpha: 0.42)
  /// Near-black bean for the dimension badge.
  private let bean = NSColor(red: 0.11, green: 0.075, blue: 0.05, alpha: 0.92)

  private var hasSettled = false

  // Gene - Nov, 08, 2026: Updated CaptureOverlayView initializer to accept initialMode and onRecordCapture.
  // Gene - Nov, 13, 2026: Accept OverlayRecordOptions and initialize mic level monitor when recordMic is active.
  /*
  init(
    frame: NSRect,
    screenImage: CGImage?,
    scaleFactor: CGFloat,
    initialMode: String = "capture",
    onCapture: @escaping (CGImage?) -> Void,
    onPanoramicCapture: ((NSRect) -> Void)? = nil,
    onRecordCapture: ((NSRect) -> Void)? = nil,
    onCancel: @escaping () -> Void
  ) {
    self.screenImage = screenImage
    self.scaleFactor = scaleFactor
    self.initialMode = initialMode
    self.onCapture = onCapture
    self.onPanoramicCapture = onPanoramicCapture
    self.onRecordCapture = onRecordCapture
    self.onCancel = onCancel
    super.init(frame: frame)
    self.wantsLayer = true
  }
  */
  // Gene - Nov, 13, 2026: Added optional onActivateScreen callback and resetSelectionToIdle() helper for multi-monitor coordination.
  // Old implementation:
  // init(
  //   frame: NSRect,
  //   screenImage: CGImage?,
  //   scaleFactor: CGFloat,
  //   initialMode: String = "capture",
  //   initialRecordOptions: OverlayRecordOptions = OverlayRecordOptions(),
  //   onCapture: @escaping (CGImage?) -> Void,
  //   onPanoramicCapture: ((NSRect) -> Void)? = nil,
  //   onRecordCapture: ((NSRect, OverlayRecordOptions) -> Void)? = nil,
  //   onCancel: @escaping () -> Void
  // ) {
  //   self.screenImage = screenImage
  //   self.scaleFactor = scaleFactor
  //   self.initialMode = initialMode
  //   self.recordOptions = initialRecordOptions
  //   self.onCapture = onCapture
  //   self.onPanoramicCapture = onPanoramicCapture
  //   self.onRecordCapture = onRecordCapture
  //   self.onCancel = onCancel
  //   super.init(frame: frame)
  //   self.wantsLayer = true
  //   if initialMode == "record" && initialRecordOptions.recordMic {
  //     refreshMicMonitor()
  //   }
  // }
  // Gene - Dec, 26, 2026: accept (CGImage?, NSRect?) in CaptureOverlayView.init
  // Old implementation:
  // init(
  //   frame: NSRect,
  //   screenImage: CGImage?,
  //   scaleFactor: CGFloat,
  //   initialMode: String = "capture",
  //   initialRecordOptions: OverlayRecordOptions = OverlayRecordOptions(),
  //   onActivateScreen: ((NSWindow) -> Void)? = nil,
  //   onCapture: @escaping (CGImage?) -> Void,
  //   onPanoramicCapture: ((NSRect) -> Void)? = nil,
  //   onRecordCapture: ((NSRect, OverlayRecordOptions) -> Void)? = nil,
  //   onCancel: @escaping () -> Void
  // )
  init(
    frame: NSRect,
    screenImage: CGImage?,
    scaleFactor: CGFloat,
    initialMode: String = "capture",
    initialRecordOptions: OverlayRecordOptions = OverlayRecordOptions(),
    // Gene - Nov, 24, 2026: Pass active NSWindow reference to onActivateScreen instead of void closure.
    // onActivateScreen: (() -> Void)? = nil,
    onActivateScreen: ((NSWindow) -> Void)? = nil,
    onCapture: @escaping (CGImage?, NSRect?) -> Void,
    onPanoramicCapture: ((NSRect) -> Void)? = nil,
    onRecordCapture: ((NSRect, OverlayRecordOptions) -> Void)? = nil,
    onCancel: @escaping () -> Void
  ) {
    self.screenImage = screenImage
    self.scaleFactor = scaleFactor
    self.initialMode = initialMode
    self.recordOptions = initialRecordOptions
    self.onActivateScreen = onActivateScreen
    self.onCapture = onCapture
    self.onPanoramicCapture = onPanoramicCapture
    self.onRecordCapture = onRecordCapture
    self.onCancel = onCancel
    super.init(frame: frame)
    self.wantsLayer = true
    if initialMode == "record" && initialRecordOptions.recordMic {
      refreshMicMonitor()
    }
  }

  func resetSelectionToIdle() {
    if case .idle = mode, selection == nil { return }
    selection = nil
    mode = .idle
    clearToolbarRects()
    refreshChrome()
  }

  deinit {
    stopMicMonitor()
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func stopMicMonitor() {
    micMonitor?.stop()
    micMonitor = nil
    micLevel = 0.0
  }

  private func refreshMicMonitor() {
    stopMicMonitor()
    guard initialMode == "record" && recordOptions.recordMic else {
      needsDisplay = true
      return
    }
    let status = AVCaptureDevice.authorizationStatus(for: .audio)
    if status == .notDetermined {
      AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
        DispatchQueue.main.async {
          guard let strongSelf = self else { return }
          if granted && strongSelf.recordOptions.recordMic {
            strongSelf.startMicMonitorInternal()
          } else if !granted {
            strongSelf.recordOptions.recordMic = false
            strongSelf.needsDisplay = true
          }
        }
      }
    } else if status == .authorized {
      startMicMonitorInternal()
    }
  }

  private func startMicMonitorInternal() {
    micMonitor = OverlayMicLevelMonitor(deviceId: recordOptions.micDeviceId) { [weak self] lvl in
      guard let strongSelf = self else { return }
      strongSelf.micLevel = lvl
      strongSelf.needsDisplay = true
    }
  }

  override var acceptsFirstResponder: Bool {
    return true
  }

  /// Act on the very first click, rather than swallowing it to activate.
  ///
  /// AppKit's default is to consume the click that brings an inactive app
  /// forward. A capture triggered by its global hotkey is *always* that case —
  /// the user is in some other app — so the press that started the selection
  /// never reached `mouseDown`. Clicking captured nothing (the unpaired
  /// mouse-up cancels) and dragging drew no region, which is to say the
  /// shortcut only worked when SnipSnap already happened to be frontmost.
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
    return true
  }

  // MARK: - Tracking

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas {
      removeTrackingArea(area)
    }
    addTrackingArea(
      NSTrackingArea(
        rect: bounds,
        options: [.activeAlways, .mouseMoved, .inVisibleRect],
        owner: self,
        userInfo: nil
      )
    )
  }

  // Gene - Oct, 27, 2026: Updated mouseMoved and resetCursorRects to track panoramicButtonRect.
  // Old implementation:
  // override func mouseMoved(with event: NSEvent) {
  //   let point = convert(event.locationInWindow, from: nil)
  //   let captureHot = !captureButtonRect.isEmpty && captureButtonRect.contains(point)
  //   let cancelHot = !cancelButtonRect.isEmpty && cancelButtonRect.contains(point)
  //   if captureHot != captureButtonHot || cancelHot != cancelButtonHot {
  //     captureButtonHot = captureHot
  //     cancelButtonHot = cancelHot
  //     needsDisplay = true
  //   }
  // }
  //
  // override func resetCursorRects() {
  //   addCursorRect(bounds, cursor: .crosshair)
  //
  //   guard case .adjusting = mode, let sel = selection else { return }
  //   addCursorRect(sel, cursor: .openHand)
  //   for (grip, rect) in gripRects(for: sel) {
  //     addCursorRect(rect, cursor: cursor(for: grip))
  //   }
  //   if !captureButtonRect.isEmpty {
  //     addCursorRect(captureButtonRect, cursor: .pointingHand)
  //   }
  //   if !cancelButtonRect.isEmpty {
  //     addCursorRect(cancelButtonRect, cursor: .pointingHand)
  //   }
  // }
  // Gene - Oct, 30, 2026: Switched off panoramicButtonHot tracking and cursor rect for beta testing.
  // Old implementation:
  // override func mouseMoved(with event: NSEvent) {
  //   let point = convert(event.locationInWindow, from: nil)
  //   let captureHot = !captureButtonRect.isEmpty && captureButtonRect.contains(point)
  //   let panoramicHot = !panoramicButtonRect.isEmpty && panoramicButtonRect.contains(point)
  //   let cancelHot = !cancelButtonRect.isEmpty && cancelButtonRect.contains(point)
  //   if captureHot != captureButtonHot || panoramicHot != panoramicButtonHot || cancelHot != cancelButtonHot {
  //     captureButtonHot = captureHot
  //     panoramicButtonHot = panoramicHot
  //     cancelButtonHot = cancelHot
  //     needsDisplay = true
  //   }
  // }
  //
  // override func resetCursorRects() {
  //   addCursorRect(bounds, cursor: .crosshair)
  //
  //   guard case .adjusting = mode, let sel = selection else { return }
  //   addCursorRect(sel, cursor: .openHand)
  //   for (grip, rect) in gripRects(for: sel) {
  //     addCursorRect(rect, cursor: cursor(for: grip))
  //   }
  //   if !captureButtonRect.isEmpty {
  //     addCursorRect(captureButtonRect, cursor: .pointingHand)
  //   }
  //   if !panoramicButtonRect.isEmpty {
  //     addCursorRect(panoramicButtonRect, cursor: .pointingHand)
  //   }
  //   if !cancelButtonRect.isEmpty {
  //     addCursorRect(cancelButtonRect, cursor: .pointingHand)
  //   }
  // }
  // Gene - Nov, 08, 2026: Track hover and cursor rects for recordButtonRect alongside captureButtonRect and cancelButtonRect.
  // Old implementation:
  // override func mouseMoved(with event: NSEvent) {
  //   let point = convert(event.locationInWindow, from: nil)
  //   let captureHot = !captureButtonRect.isEmpty && captureButtonRect.contains(point)
  //   let cancelHot = !cancelButtonRect.isEmpty && cancelButtonRect.contains(point)
  //   if captureHot != captureButtonHot || cancelHot != cancelButtonHot {
  //     captureButtonHot = captureHot
  //     cancelButtonHot = cancelHot
  //     needsDisplay = true
  //   }
  // }
  // Gene - Nov, 13, 2026: Track hover and cursor rects for all Snagit preset & pre-recording toolbar controls.
  /*
  override func mouseMoved(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let captureHot = !captureButtonRect.isEmpty && captureButtonRect.contains(point)
    let recordHot = !recordButtonRect.isEmpty && recordButtonRect.contains(point)
    let cancelHot = !cancelButtonRect.isEmpty && cancelButtonRect.contains(point)
    if captureHot != captureButtonHot || recordHot != recordButtonHot || cancelHot != cancelButtonHot {
      captureButtonHot = captureHot
      recordButtonHot = recordHot
      cancelButtonHot = cancelHot
      needsDisplay = true
    }
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .crosshair)

    guard case .adjusting = mode, let sel = selection else { return }
    addCursorRect(sel, cursor: .openHand)
    for (grip, rect) in gripRects(for: sel) {
      addCursorRect(rect, cursor: cursor(for: grip))
    }
    if !captureButtonRect.isEmpty {
      addCursorRect(captureButtonRect, cursor: .pointingHand)
    }
    if !recordButtonRect.isEmpty {
      addCursorRect(recordButtonRect, cursor: .pointingHand)
    }
    if !cancelButtonRect.isEmpty {
      addCursorRect(cancelButtonRect, cursor: .pointingHand)
    }
  }
  */
  // Gene - Nov, 20, 2026: Added hover tracking and cursor rect for re-enabled [Scroll] button alongside Capture and Video controls.
  // Old implementation:
  // override func mouseMoved(with event: NSEvent) {
  //   let pt = convert(event.locationInWindow, from: nil)
  //   let captureHot = !captureButtonRect.isEmpty && captureButtonRect.contains(pt)
  //   let recordHot = !recordButtonRect.isEmpty && recordButtonRect.contains(pt)
  //   let cancelHot = (!cancelButtonRect.isEmpty && cancelButtonRect.contains(pt)) ||
  //     (!idleCancelRect.isEmpty && idleCancelRect.contains(pt))
  //   ...
  //   if captureHot != captureButtonHot ||
  //     recordHot != recordButtonHot ||
  //     cancelHot != cancelButtonHot ||
  //     nextChip != hotChipKey
  //   {
  //     captureButtonHot = captureHot
  //     recordButtonHot = recordHot
  //     cancelButtonHot = cancelHot
  //     hotChipKey = nextChip
  //     needsDisplay = true
  //   }
  // }
  override func mouseMoved(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    let captureHot = !captureButtonRect.isEmpty && captureButtonRect.contains(pt)
    let recordHot = !recordButtonRect.isEmpty && recordButtonRect.contains(pt)
    let panoramicHot = !panoramicButtonRect.isEmpty && panoramicButtonRect.contains(pt)
    let cancelHot = (!cancelButtonRect.isEmpty && cancelButtonRect.contains(pt)) ||
      (!idleCancelRect.isEmpty && idleCancelRect.contains(pt))
    let chipPairs: [(String, NSRect)] = [
      ("idleFull", idleFullRect),
      ("idle1080", idle1080Rect),
      ("idle720", idle720Rect),
      ("idleCancel", idleCancelRect),
      ("tbFull", tbPresetFullRect),
      ("tb1080", tbPreset1080Rect),
      ("tb720", tbPreset720Rect),
      ("tbFps", tbFpsRect),
      ("tbMic", tbMicRect),
      ("tbMicChev", tbMicChevronRect),
      ("tbSys", tbSysAudioRect),
      ("tbCursor", tbCursorRect),
      ("tbImage", tbImageRect),
    ]
    var nextChip = ""
    for (keyName, rectBox) in chipPairs {
      if !rectBox.isEmpty && rectBox.contains(pt) {
        nextChip = keyName
        break
      }
    }
    if captureHot != captureButtonHot ||
      recordHot != recordButtonHot ||
      panoramicHot != panoramicButtonHot ||
      cancelHot != cancelButtonHot ||
      nextChip != hotChipKey
    {
      captureButtonHot = captureHot
      recordButtonHot = recordHot
      panoramicButtonHot = panoramicHot
      cancelButtonHot = cancelHot
      hotChipKey = nextChip
      needsDisplay = true
    }
  }

  override func resetCursorRects() {
    addCursorRect(bounds, cursor: .crosshair)

    for rectBox in [idleFullRect, idle1080Rect, idle720Rect, idleCancelRect] where !rectBox.isEmpty {
      addCursorRect(rectBox, cursor: .pointingHand)
    }

    guard case .adjusting = mode, let sel = selection else { return }
    addCursorRect(sel, cursor: .openHand)
    for (gItem, gRect) in gripRects(for: sel) {
      addCursorRect(gRect, cursor: cursor(for: gItem))
    }
    let toolbarRects = [
      captureButtonRect, recordButtonRect, panoramicButtonRect, cancelButtonRect,
      tbPresetFullRect, tbPreset1080Rect, tbPreset720Rect,
      tbFpsRect, tbMicRect, tbMicChevronRect, tbSysAudioRect, tbCursorRect, tbImageRect
    ]
    for btnRect in toolbarRects where !btnRect.isEmpty {
      addCursorRect(btnRect, cursor: .pointingHand)
    }
  }

  private func cursor(for grip: SelectionGrip) -> NSCursor {
    switch grip {
    case .left, .right: return .resizeLeftRight
    case .top, .bottom: return .resizeUpDown
    default: return .crosshair
    }
  }

  private func refreshChrome() {
    needsDisplay = true
    window?.invalidateCursorRects(for: self)
  }

  // MARK: - Geometry

  private func gripRects(for sel: NSRect) -> [(SelectionGrip, NSRect)] {
    let h = gripSize
    func box(_ cx: CGFloat, _ cy: CGFloat) -> NSRect {
      NSRect(x: cx - h / 2, y: cy - h / 2, width: h, height: h)
    }
    return [
      (.bottomLeft, box(sel.minX, sel.minY)),
      (.bottom, box(sel.midX, sel.minY)),
      (.bottomRight, box(sel.maxX, sel.minY)),
      (.right, box(sel.maxX, sel.midY)),
      (.topRight, box(sel.maxX, sel.maxY)),
      (.top, box(sel.midX, sel.maxY)),
      (.topLeft, box(sel.minX, sel.maxY)),
      (.left, box(sel.minX, sel.midY)),
    ]
  }

  /// Grips first, then the body — a corner grip overlaps the body and the user
  /// aiming at it means to resize.
  private func grip(at point: NSPoint, in sel: NSRect) -> SelectionGrip? {
    for (grip, rect) in gripRects(for: sel) where rect.insetBy(dx: -3, dy: -3).contains(point) {
      return grip
    }
    return sel.contains(point) ? .body : nil
  }

  private func resized(_ rect: NSRect, grip: SelectionGrip, by delta: NSSize) -> NSRect {
    var minX = rect.minX, maxX = rect.maxX
    var minY = rect.minY, maxY = rect.maxY

    switch grip {
    case .left, .topLeft, .bottomLeft: minX += delta.width
    case .right, .topRight, .bottomRight: maxX += delta.width
    default: break
    }
    switch grip {
    case .bottom, .bottomLeft, .bottomRight: minY += delta.height
    case .top, .topLeft, .topRight: maxY += delta.height
    default: break
    }

    // Normalised so dragging an edge past its opposite flips rather than
    // collapsing to nothing.
    let r = NSRect(
      x: min(minX, maxX),
      y: min(minY, maxY),
      width: abs(maxX - minX),
      height: abs(maxY - minY)
    )
    return clamped(r)
  }

  private func clamped(_ rect: NSRect) -> NSRect {
    var r = rect.intersection(bounds)
    if r.isNull { r = .zero }
    return r
  }

  private func moved(_ rect: NSRect, by delta: NSSize) -> NSRect {
    var r = rect.offsetBy(dx: delta.width, dy: delta.height)
    if r.minX < bounds.minX { r.origin.x = bounds.minX }
    if r.minY < bounds.minY { r.origin.y = bounds.minY }
    if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
    if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
    return r
  }

  private func isUsable(_ rect: NSRect) -> Bool {
    rect.width >= minSelectionSide && rect.height >= minSelectionSide
  }

  // MARK: - Mouse

  // Gene - Nov, 13, 2026: Handle Snagit quick presets and pre-recording toolbar controls in mouseDown, mouseUp, and settle handlers.
  /*
  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    dragOrigin = point

    if case .adjusting = mode, let sel = selection {
      if !cancelButtonRect.isEmpty && cancelButtonRect.contains(point) {
        settleCancelled()
        return
      }
      if !captureButtonRect.isEmpty && captureButtonRect.contains(point) {
        captureCurrentSelection()
        return
      }
      if !recordButtonRect.isEmpty && recordButtonRect.contains(point) {
        startRecordSelection()
        return
      }
      if let grip = grip(at: point, in: sel) {
        selectionAtDragStart = sel
        mode = (grip == .body) ? .moving : .resizing(grip)
        refreshChrome()
        return
      }
    }

    selection = NSRect(origin: point, size: .zero)
    mode = .drawing
    refreshChrome()
  }
  */
  override func mouseDown(with event: NSEvent) {
    // Gene - Nov, 13, 2026: Promote clicked monitor's overlay window to key and clear sibling monitor selections.
    // Gene - Nov, 24, 2026: Pass exact clicked NSWindow so sibling clearing never clears the clicked panel itself.
    // Old implementation:
    // self.window?.makeKey()
    // onActivateScreen?()
    if let activeWin = self.window {
      activeWin.makeKey()
      onActivateScreen?(activeWin)
    }
    let pt = convert(event.locationInWindow, from: nil)
    dragOrigin = pt

    if case .idle = mode, initialMode == "record" {
      if !idleCancelRect.isEmpty && idleCancelRect.contains(pt) {
        settleCancelled()
        return
      }
      if !idleFullRect.isEmpty && idleFullRect.contains(pt) {
        applyPresetSelection(pixelW: 0, pixelH: 0, full: true)
        return
      }
      if !idle1080Rect.isEmpty && idle1080Rect.contains(pt) {
        applyPresetSelection(pixelW: 1920, pixelH: 1080, full: false)
        return
      }
      if !idle720Rect.isEmpty && idle720Rect.contains(pt) {
        applyPresetSelection(pixelW: 1280, pixelH: 720, full: false)
        return
      }
    }

    if case .adjusting = mode, let sel = selection {
      if !cancelButtonRect.isEmpty && cancelButtonRect.contains(pt) {
        settleCancelled()
        return
      }
      if !captureButtonRect.isEmpty && captureButtonRect.contains(pt) {
        captureCurrentSelection()
        return
      }
      // Gene - Nov, 20, 2026: Handle [Scroll] button click in overlay action toolbar.
      if !panoramicButtonRect.isEmpty && panoramicButtonRect.contains(pt) {
        startPanoramicCapture()
        return
      }
      // Gene - Nov, 13, 2026: In capture mode, clicking Video switches in-place to the Snagit Pre-Recording Toolbar; in record mode, Rec starts recording.
      // Old implementation:
      // if !recordButtonRect.isEmpty && recordButtonRect.contains(pt) {
      //   startRecordSelection()
      //   return
      // }
      if !recordButtonRect.isEmpty && recordButtonRect.contains(pt) {
        if initialMode == "record" {
          startRecordSelection()
        } else {
          recordOptions.isFullScreen = (abs(sel.width - bounds.width) < 4 && abs(sel.height - bounds.height) < 4)
          initialMode = "record"
          refreshMicMonitor()
          refreshChrome()
        }
        return
      }
      if initialMode == "record" {
        if !tbPresetFullRect.isEmpty && tbPresetFullRect.contains(pt) {
          applyPresetSelection(pixelW: 0, pixelH: 0, full: true)
          return
        }
        if !tbPreset1080Rect.isEmpty && tbPreset1080Rect.contains(pt) {
          applyPresetSelection(pixelW: 1920, pixelH: 1080, full: false)
          return
        }
        if !tbPreset720Rect.isEmpty && tbPreset720Rect.contains(pt) {
          applyPresetSelection(pixelW: 1280, pixelH: 720, full: false)
          return
        }
        if !tbFpsRect.isEmpty && tbFpsRect.contains(pt) {
          recordOptions.fps = (recordOptions.fps == 60) ? 30 : 60
          needsDisplay = true
          return
        }
        if !tbMicChevronRect.isEmpty && tbMicChevronRect.contains(pt) {
          showMicPickerMenu(anchorRect: tbMicChevronRect)
          return
        }
        if !tbMicRect.isEmpty && tbMicRect.contains(pt) {
          recordOptions.recordMic = !recordOptions.recordMic
          refreshMicMonitor()
          needsDisplay = true
          return
        }
        if !tbSysAudioRect.isEmpty && tbSysAudioRect.contains(pt) {
          recordOptions.recordSystemAudio = !recordOptions.recordSystemAudio
          needsDisplay = true
          return
        }
        if !tbCursorRect.isEmpty && tbCursorRect.contains(pt) {
          let nextVal = !(recordOptions.recordCursor && recordOptions.highlightClicks)
          recordOptions.recordCursor = nextVal
          recordOptions.highlightClicks = nextVal
          needsDisplay = true
          return
        }
        // Gene - Nov, 13, 2026: Clicking Image in record toolbar switches back to Capture/Video selector on the same selection.
        // Old implementation:
        // if !tbImageRect.isEmpty && tbImageRect.contains(pt) {
        //   captureCurrentSelection()
        //   return
        // }
        if !tbImageRect.isEmpty && tbImageRect.contains(pt) {
          initialMode = "capture"
          stopMicMonitor()
          refreshChrome()
          return
        }
      }
      if let gHit = grip(at: pt, in: sel) {
        selectionAtDragStart = sel
        mode = (gHit == .body) ? .moving : .resizing(gHit)
        refreshChrome()
        return
      }
    }

    selection = NSRect(origin: pt, size: .zero)
    mode = .drawing
    refreshChrome()
  }

  private func applyPresetSelection(pixelW: Int, pixelH: Int, full: Bool) {
    if full {
      selection = bounds
      recordOptions.isFullScreen = true
    } else {
      let denom = max(CGFloat(1.0), scaleFactor)
      let ptW = min(bounds.width - 16, max(120, CGFloat(pixelW) / denom))
      let ptH = min(bounds.height - 16, max(120, CGFloat(pixelH) / denom))
      let originX = max(bounds.minX, (bounds.width - ptW) / 2.0)
      let originY = max(bounds.minY, (bounds.height - ptH) / 2.0)
      selection = NSRect(x: originX, y: originY, width: ptW, height: ptH)
      recordOptions.isFullScreen = false
    }
    mode = .adjusting
    refreshChrome()
  }

  private func showMicPickerMenu(anchorRect: NSRect) {
    let devices = CapturePlugin.enumerateAudioInputDevices()
    let menu = NSMenu(title: "Microphones")
    if devices.isEmpty {
      let emptyItem = NSMenuItem(title: "No audio input devices", action: nil, keyEquivalent: "")
      emptyItem.isEnabled = false
      menu.addItem(emptyItem)
    } else {
      for dev in devices {
        let devId = (dev["id"] as? String) ?? ""
        let devName = (dev["name"] as? String) ?? "Microphone"
        let isDef = (dev["isDefault"] as? Bool) ?? false
        let title = isDef ? "\(devName) (Default)" : devName
        let item = NSMenuItem(title: title, action: #selector(handleMicMenuSelection(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = devId
        let isSelected = (recordOptions.micDeviceId == devId) || (recordOptions.micDeviceId == nil && isDef)
        item.state = isSelected ? .on : .off
        menu.addItem(item)
      }
    }
    menu.popUp(positioning: nil, at: NSPoint(x: anchorRect.minX, y: anchorRect.maxY + 4), in: self)
  }

  @objc private func handleMicMenuSelection(_ sender: NSMenuItem) {
    guard let chosenId = sender.representedObject as? String, !chosenId.isEmpty else { return }
    recordOptions.micDeviceId = chosenId
    recordOptions.recordMic = true
    refreshMicMonitor()
    needsDisplay = true
  }

  override func mouseDragged(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    let delta = NSSize(width: pt.x - dragOrigin.x, height: pt.y - dragOrigin.y)

    switch mode {
    case .drawing:
      selection = clamped(normalizedRect(from: dragOrigin, to: pt))
    case .moving:
      selection = moved(selectionAtDragStart, by: delta)
    case .resizing(let gMode):
      selection = resized(selectionAtDragStart, grip: gMode, by: delta)
    case .idle, .adjusting:
      return
    }
    if let selNow = selection {
      recordOptions.isFullScreen = (abs(selNow.width - bounds.width) < 2 && abs(selNow.height - bounds.height) < 2)
    }
    needsDisplay = true
  }

  override func mouseUp(with event: NSEvent) {
    switch mode {
    case .drawing:
      guard let sel = selection else {
        settleCancelled()
        return
      }
      // Gene - Nov, 13, 2026: In record mode, a click without drag opens full-screen Snagit pre-recording toolbar instead of starting unconfirmed.
      /*
      if !isUsable(sel) {
        selection = nil
        mode = .idle
        if initialMode == "record" {
          settleRecord(with: bounds)
        } else {
          settle(with: screenImage)
        }
        return
      }
      */
      // Gene - Nov, 13, 2026: Settle full-display selection on a click without drag in both capture and record modes so the [Capture] / [Video] selector appears.
      // Old implementation:
      // if !isUsable(sel) {
      //   if initialMode == "record" {
      //     selection = bounds
      //     recordOptions.isFullScreen = true
      //     mode = .adjusting
      //     refreshChrome()
      //   } else {
      //     selection = nil
      //     mode = .idle
      //     settle(with: screenImage)
      //   }
      //   return
      // }
      if !isUsable(sel) {
        selection = bounds
        recordOptions.isFullScreen = true
        mode = .adjusting
        refreshChrome()
        return
      }
      recordOptions.isFullScreen = (abs(sel.width - bounds.width) < 2 && abs(sel.height - bounds.height) < 2)
      mode = .adjusting
      refreshChrome()

    case .moving, .resizing:
      if let sel = selection, isUsable(sel) {
        recordOptions.isFullScreen = (abs(sel.width - bounds.width) < 2 && abs(sel.height - bounds.height) < 2)
        mode = .adjusting
      } else {
        selection = nil
        mode = .idle
      }
      refreshChrome()

    case .idle, .adjusting:
      break
    }
  }

  override func rightMouseDown(with event: NSEvent) {
    settleCancelled()
  }

  override func keyDown(with event: NSEvent) {
    let escape: UInt16 = 53
    let returnKey: UInt16 = 36
    let keypadEnter: UInt16 = 76
    let space: UInt16 = 49

    switch event.keyCode {
    case escape:
      settleCancelled()
    case returnKey, keypadEnter, space:
      // Gene - Nov, 08, 2026: Confirm selection as Record if initialMode == "record", otherwise Capture.
      // Gene - Nov, 24, 2026: Support initialMode == "scrolling" to confirm Panoramic Scroll on Enter/Space.
      if initialMode == "record" {
        startRecordSelection()
      } else if initialMode == "scrolling" {
        startPanoramicCapture()
      } else {
        captureCurrentSelection()
      }
    default:
      break
    }
  }

  // MARK: - Settling

  private func captureCurrentSelection() {
    guard let sel = selection, isUsable(sel) else { return }
    // Gene - Dec, 26, 2026: forward selection rect so native emits last capture bounds
    // settle(with: croppedImage(for: sel) ?? screenImage)
    settle(with: croppedImage(for: sel) ?? screenImage, selRect: sel)
  }

  // Gene - Nov, 08, 2026: Added startRecordSelection and settleRecord for initiating area/screen recording from the overlay.
  private func startRecordSelection() {
    guard let sel = selection, isUsable(sel) else { return }
    settleRecord(with: sel)
  }

  private func settleRecord(with rect: NSRect) {
    guard !hasSettled else { return }
    hasSettled = true
    stopMicMonitor()
    mode = .idle
    recordOptions.isFullScreen = recordOptions.isFullScreen ||
      (abs(rect.width - bounds.width) < 2 && abs(rect.height - bounds.height) < 2)
    onRecordCapture?(rect, recordOptions)
  }

  // Gene - Oct, 27, 2026: Added startPanoramicCapture to settle with selected rect for panoramic capture.
  private func startPanoramicCapture() {
    guard let sel = selection, isUsable(sel) else { return }
    settlePanoramic(with: sel)
  }

  private func settlePanoramic(with rect: NSRect) {
    guard !hasSettled else { return }
    hasSettled = true
    stopMicMonitor()
    mode = .idle
    onPanoramicCapture?(rect)
  }

  /// Crops the pre-captured screen bitmap to [rect], which is in view
  /// coordinates: bottom-left origin, points not pixels.
  private func croppedImage(for rect: NSRect) -> CGImage? {
    guard let screenImage = screenImage else { return nil }

    let imgWidth = CGFloat(screenImage.width)
    let imgHeight = CGFloat(screenImage.height)
    let scaleX = imgWidth / bounds.width
    let scaleY = imgHeight / bounds.height

    // In NSView, (0, 0) is bottom-left. In CGImage, (0, 0) is top-left.
    let cropX = rect.minX * scaleX
    let cropY = (bounds.height - rect.maxY) * scaleY
    let cropWidth = rect.width * scaleX
    let cropHeight = rect.height * scaleY

    let cropRect = CGRect(
      x: max(0, cropX),
      y: max(0, cropY),
      width: min(imgWidth - cropX, cropWidth),
      height: min(imgHeight - cropY, cropHeight)
    )
    guard cropRect.width > 0 && cropRect.height > 0 else { return nil }
    return screenImage.cropping(to: cropRect)
  }

  /// Hands back a captured image, once.
  // Gene - Dec, 26, 2026: pass optional selection rect to onCapture
  // private func settle(with image: CGImage?) {
  //   guard !hasSettled else { return }
  //   hasSettled = true
  //   stopMicMonitor()
  //   mode = .idle
  //   onCapture(image)
  // }
  private func settle(with image: CGImage?, selRect: NSRect? = nil) {
    guard !hasSettled else { return }
    hasSettled = true
    stopMicMonitor()
    mode = .idle
    onCapture(image, selRect)
  }

  /// Cancels the capture, once.
  private func settleCancelled() {
    guard !hasSettled else { return }
    hasSettled = true
    stopMicMonitor()
    mode = .idle
    onCancel()
  }

  // MARK: - Drawing

  // Gene - Nov, 13, 2026: Render Snagit idle quick presets and rich Pre-Recording Toolbar when initialMode == "record".
  /*
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)

    backdrop.setFill()
    dirtyRect.fill()

    let showChrome: Bool
    switch mode {
    case .idle: showChrome = false
    default: showChrome = true
    }
    guard showChrome, let selRect = selection, selRect.width > 0, selRect.height > 0 else {
      captureButtonRect = .zero
      cancelButtonRect = .zero
      return
    }
    ...
    if settled {
      drawGrips(for: selRect, accent: accent)
      drawCaptureButton(for: selRect, accent: accent)
    } else {
      captureButtonRect = .zero
      panoramicButtonRect = .zero
      cancelButtonRect = .zero
    }
  }
  */
  private func clearToolbarRects() {
    captureButtonRect = .zero
    panoramicButtonRect = .zero
    recordButtonRect = .zero
    cancelButtonRect = .zero
    tbPresetFullRect = .zero
    tbPreset1080Rect = .zero
    tbPreset720Rect = .zero
    tbFpsRect = .zero
    tbMicRect = .zero
    tbMicChevronRect = .zero
    tbSysAudioRect = .zero
    tbCursorRect = .zero
    tbImageRect = .zero
  }

  private func clearIdlePresetRects() {
    idleFullRect = .zero
    idle1080Rect = .zero
    idle720Rect = .zero
    idleCancelRect = .zero
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)

    backdrop.setFill()
    dirtyRect.fill()

    let showChrome: Bool
    switch mode {
    case .idle: showChrome = false
    default: showChrome = true
    }
    guard showChrome, let selRect = selection, selRect.width > 0, selRect.height > 0 else {
      clearToolbarRects()
      if case .idle = mode, initialMode == "record" {
        drawIdleRecordPresetsBar()
      } else {
        clearIdlePresetRects()
      }
      return
    }
    clearIdlePresetRects()

    // Knock out selection area to reveal the bright desktop underneath
    NSGraphicsContext.current?.compositingOperation = .clear
    NSColor.clear.setFill()
    selRect.fill()
    NSGraphicsContext.current?.compositingOperation = .sourceOver

    let strokePath = NSBezierPath(rect: selRect)
    strokePath.lineWidth = 1.5
    NSColor.white.setStroke()
    strokePath.stroke()

    let accent = coffee
    if selRect.width > 3 && selRect.height > 3 {
      let innerPath = NSBezierPath(rect: selRect.insetBy(dx: 1, dy: 1))
      innerPath.lineWidth = 1.0
      accent.withAlphaComponent(0.9).setStroke()
      innerPath.stroke()
    }

    drawDimensionBadge(for: selRect)

    var settled = false
    if case .adjusting = mode { settled = true }
    if case .moving = mode { settled = true }
    if case .resizing = mode { settled = true }

    if settled {
      drawGrips(for: selRect, accent: accent)
      if initialMode == "record" {
        drawSnagitRecordToolbar(for: selRect, accent: accent)
      } else {
        drawCaptureButton(for: selRect, accent: accent)
      }
    } else {
      clearToolbarRects()
    }
  }

  private func drawPillChip(
    rect box: NSRect,
    label: String,
    active: Bool,
    hot: Bool,
    activeColor: NSColor,
    dotColor: NSColor? = nil
  ) {
    let pill = NSBezierPath(roundedRect: box, xRadius: box.height / 2, yRadius: box.height / 2)
    if active {
      let fill = hot ? (activeColor.blended(withFraction: 0.25, of: .white) ?? activeColor) : activeColor
      fill.setFill()
    } else {
      let base = hot ? NSColor(white: 1.0, alpha: 0.22) : NSColor(white: 1.0, alpha: 0.11)
      base.setFill()
    }
    pill.fill()
    NSColor(white: 1.0, alpha: active ? 0.42 : 0.2).setStroke()
    pill.lineWidth = 1.0
    pill.stroke()

    let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: NSColor.white
    ]
    let attr = NSAttributedString(string: label, attributes: attrs)
    let tSize = attr.size()
    if let dCol = dotColor {
      let dotD: CGFloat = 7
      let contentW = dotD + 5 + tSize.width
      let startX = box.midX - contentW / 2
      dCol.setFill()
      NSBezierPath(ovalIn: NSRect(x: startX, y: box.midY - dotD / 2, width: dotD, height: dotD)).fill()
      attr.draw(at: NSPoint(x: startX + dotD + 5, y: box.midY - tSize.height / 2))
    } else {
      attr.draw(at: NSPoint(x: box.midX - tSize.width / 2, y: box.midY - tSize.height / 2))
    }
  }

  private func drawIdleRecordPresetsBar() {
    let barW: CGFloat = 530
    let barH: CGFloat = 44
    let barX = max(12, bounds.midX - barW / 2)
    let barY = max(24, bounds.height - barH - 64)
    let barRect = NSRect(x: barX, y: barY, width: barW, height: barH)

    let barPath = NSBezierPath(roundedRect: barRect, xRadius: barH / 2, yRadius: barH / 2)
    bean.setFill()
    barPath.fill()
    NSColor(white: 1.0, alpha: 0.25).setStroke()
    barPath.lineWidth = 1.0
    barPath.stroke()

    let prompt = "Drag region or select:"
    let pAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
      .foregroundColor: NSColor(white: 1.0, alpha: 0.85)
    ]
    let pAttr = NSAttributedString(string: prompt, attributes: pAttrs)
    let pSize = pAttr.size()
    pAttr.draw(at: NSPoint(x: barRect.minX + 14, y: barRect.midY - pSize.height / 2))

    let btnH: CGFloat = 26
    let by = barRect.midY - btnH / 2
    var cursorX = barRect.minX + 14 + pSize.width + 10

    idleFullRect = NSRect(x: cursorX, y: by, width: 90, height: btnH)
    drawPillChip(rect: idleFullRect, label: "Full Screen", active: false, hot: hotChipKey == "idleFull", activeColor: coffee)
    cursorX += 96

    idle1080Rect = NSRect(x: cursorX, y: by, width: 84, height: btnH)
    drawPillChip(rect: idle1080Rect, label: "1920×1080", active: false, hot: hotChipKey == "idle1080", activeColor: coffee)
    cursorX += 90

    idle720Rect = NSRect(x: cursorX, y: by, width: 78, height: btnH)
    drawPillChip(rect: idle720Rect, label: "1280×720", active: false, hot: hotChipKey == "idle720", activeColor: coffee)
    cursorX += 84

    idleCancelRect = NSRect(x: cursorX, y: by, width: 64, height: btnH)
    drawPillChip(rect: idleCancelRect, label: "Cancel", active: false, hot: hotChipKey == "idleCancel", activeColor: coffee)
  }

  private func drawSnagitRecordToolbar(for selRect: NSRect, accent: NSColor) {
    captureButtonRect = .zero
    panoramicButtonRect = .zero

    let barW: CGFloat = min(bounds.width - 16, 704)
    let barH: CGFloat = 44
    let presetBarH: CGFloat = 28
    let gap: CGFloat = 6
    let margin: CGFloat = 10

    // Gene - Nov, 13, 2026: Position Snagit toolbar cleanly above macOS Dock when full-display preset is selected.
    // Old implementation:
    // var barY = selRect.minY - barH - margin
    // if barY < 10 {
    //   barY = selRect.maxY + margin
    // }
    // if barY + barH > bounds.height - 10 {
    //   barY = max(12, selRect.minY + 14)
    // }
    let isFullDisplay = abs(selRect.width - bounds.width) < 4 && abs(selRect.height - bounds.height) < 4
    var barY: CGFloat
    if isFullDisplay {
      let preferredY = min(CGFloat(84), max(CGFloat(14), bounds.height * 0.16))
      barY = min(max(12, bounds.height - barH - presetBarH - gap - 12), preferredY)
    } else {
      barY = selRect.minY - barH - margin
      if barY < 10 {
        barY = selRect.maxY + margin
      }
      if barY + barH > bounds.height - 10 {
        barY = max(12, selRect.minY + 14)
      }
    }
    var barX = selRect.midX - barW / 2
    if barX < 8 { barX = 8 }
    if barX + barW > bounds.width - 8 { barX = bounds.width - barW - 8 }

    // Main Snagit pre-recording bar
    let barRect = NSRect(x: barX, y: barY, width: barW, height: barH)
    let barPath = NSBezierPath(roundedRect: barRect, xRadius: 12, yRadius: 12)
    bean.setFill()
    barPath.fill()
    NSColor(white: 1.0, alpha: 0.25).setStroke()
    barPath.lineWidth = 1.0
    barPath.stroke()

    // Upper compact preset strip above main toolbar
    let pStripW: CGFloat = 248
    var pStripY = barRect.maxY + gap
    if pStripY + presetBarH > bounds.height - 8 {
      pStripY = max(8, barRect.minY - presetBarH - gap)
    }
    let pStripX = min(bounds.width - pStripW - 8, max(8, barRect.minX))
    let pStripRect = NSRect(x: pStripX, y: pStripY, width: pStripW, height: presetBarH)
    let pStripPath = NSBezierPath(roundedRect: pStripRect, xRadius: 8, yRadius: 8)
    bean.setFill()
    pStripPath.fill()
    NSColor(white: 1.0, alpha: 0.2).setStroke()
    pStripPath.lineWidth = 1.0
    pStripPath.stroke()

    let pChipH: CGFloat = 20
    let pChipY = pStripRect.midY - pChipH / 2
    var px = pStripRect.minX + 6
    tbPresetFullRect = NSRect(x: px, y: pChipY, width: 72, height: pChipH)
    drawPillChip(rect: tbPresetFullRect, label: "Full Screen", active: recordOptions.isFullScreen, hot: hotChipKey == "tbFull", activeColor: accent)
    px += 78
    tbPreset1080Rect = NSRect(x: px, y: pChipY, width: 78, height: pChipH)
    drawPillChip(rect: tbPreset1080Rect, label: "1920×1080", active: false, hot: hotChipKey == "tb1080", activeColor: accent)
    px += 84
    tbPreset720Rect = NSRect(x: px, y: pChipY, width: 72, height: pChipH)
    drawPillChip(rect: tbPreset720Rect, label: "1280×720", active: false, hot: hotChipKey == "tb720", activeColor: accent)

    // Populate main bar controls
    let chipH: CGFloat = 28
    let cy = barRect.midY - chipH / 2
    var cx = barRect.minX + 8

    // 1. FPS toggle
    tbFpsRect = NSRect(x: cx, y: cy, width: 62, height: chipH)
    drawPillChip(rect: tbFpsRect, label: "\(recordOptions.fps) FPS", active: recordOptions.fps == 60, hot: hotChipKey == "tbFps", activeColor: accent)
    cx += 68

    // 2. Mic toggle + 5-bar live RMS meter
    tbMicRect = NSRect(x: cx, y: cy, width: 100, height: chipH)
    drawPillChip(rect: tbMicRect, label: "Mic     ", active: recordOptions.recordMic, hot: hotChipKey == "tbMic", activeColor: accent)
    // Draw 5 vertical level bars on the right half of Mic chip
    let barsStartX = tbMicRect.minX + 46
    for barIdx in 0..<5 {
      let bh: CGFloat = 4 + CGFloat(barIdx) * 2.2
      let barBox = NSRect(x: barsStartX + CGFloat(barIdx) * 6, y: cy + (chipH - bh) / 2, width: 3.5, height: bh)
      let threshold = CGFloat(barIdx + 1) * 0.18
      let lit = recordOptions.recordMic && micLevel >= threshold
      let barCol: NSColor
      if lit {
        barCol = (barIdx >= 4) ? NSColor.systemOrange : NSColor.systemGreen
      } else {
        barCol = NSColor(white: 1.0, alpha: 0.28)
      }
      barCol.setFill()
      NSBezierPath(roundedRect: barBox, xRadius: 1.5, yRadius: 1.5).fill()
    }
    cx += 102

    // 3. Mic device picker chevron
    tbMicChevronRect = NSRect(x: cx, y: cy, width: 24, height: chipH)
    drawPillChip(rect: tbMicChevronRect, label: "▾", active: false, hot: hotChipKey == "tbMicChev", activeColor: accent)
    cx += 30

    // 4. System Audio toggle
    // tbSysAudioRect = NSRect(x: cx, y: cy, width: 92, height: chipH)
    // drawPillChip(rect: tbSysAudioRect, label: "Sys Audio", active: recordOptions.recordSystemAudio, hot: hotChipKey == "tbSys", activeColor: accent)
    // cx += 98
    // Gene - Dec, 3, 2026: spell out System Audio to match Windows and widen the pill to fit
    tbSysAudioRect = NSRect(x: cx, y: cy, width: 106, height: chipH)
    drawPillChip(rect: tbSysAudioRect, label: "System Audio", active: recordOptions.recordSystemAudio, hot: hotChipKey == "tbSys", activeColor: accent)
    cx += 112

    // 5. Cursor + Click highlights toggle
    tbCursorRect = NSRect(x: cx, y: cy, width: 104, height: chipH)
    drawPillChip(rect: tbCursorRect, label: "Cursor+Click", active: recordOptions.recordCursor && recordOptions.highlightClicks, hot: hotChipKey == "tbCursor", activeColor: accent)
    cx += 110

    // 6. Switch to Image capture
    tbImageRect = NSRect(x: cx, y: cy, width: 66, height: chipH)
    drawPillChip(rect: tbImageRect, label: "Image", active: false, hot: hotChipKey == "tbImage", activeColor: accent)
    cx += 74

    // 7. Crimson Rec button & Cancel X pinned at right
    let cancelSide: CGFloat = 28
    cancelButtonRect = NSRect(x: barRect.maxX - cancelSide - 8, y: cy, width: cancelSide, height: cancelSide)
    drawCancelButton(in: cancelButtonRect, accent: accent)

    let recW: CGFloat = max(72, cancelButtonRect.minX - cx - 8)
    recordButtonRect = NSRect(x: cancelButtonRect.minX - recW - 6, y: cy, width: recW, height: chipH)
    drawPillChip(
      rect: recordButtonRect,
      label: "Rec",
      active: true,
      hot: recordButtonHot,
      activeColor: crimson,
      dotColor: .white
    )
  }

  private func drawDimensionBadge(for selRect: NSRect) {
    guard selRect.width > 40 && selRect.height > 25 else { return }

    let pixelW = Int(selRect.width * scaleFactor)
    let pixelH = Int(selRect.height * scaleFactor)
    let text = "\(pixelW) × \(pixelH) px"

    let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: NSColor.white
    ]
    let attrString = NSAttributedString(string: text, attributes: attrs)
    let textSize = attrString.size()

    let padH: CGFloat = 7
    let padV: CGFloat = 3
    let badgeW = textSize.width + padH * 2
    let badgeH = textSize.height + padV * 2

    var badgeY = selRect.maxY + 6
    if badgeY + badgeH > bounds.height - 4 {
      badgeY = selRect.maxY - badgeH - 6
    }
    var badgeX = selRect.minX
    if badgeX + badgeW > bounds.width - 4 {
      badgeX = bounds.width - badgeW - 4
    }

    let badgeRect = NSRect(x: badgeX, y: badgeY, width: badgeW, height: badgeH)
    bean.setFill()
    NSBezierPath(roundedRect: badgeRect, xRadius: 4, yRadius: 4).fill()
    attrString.draw(at: NSPoint(x: badgeX + padH, y: badgeY + padV))
  }

  private func drawGrips(for selRect: NSRect, accent: NSColor) {
    for (_, rect) in gripRects(for: selRect) {
      let path = NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2)
      NSColor.white.setFill()
      path.fill()
      accent.setStroke()
      path.lineWidth = 1.5
      path.stroke()
    }
  }

  /// The Capture button: a pill just outside the selection, flipped to
  /// whichever side has room so it never sits off screen or over the region
  /// being captured.
  // Gene - Oct, 27, 2026: Added Panoramic capture button beside the Capture button in the interactive overlay.
  // Old implementation:
  // private func drawCaptureButton(for selRect: NSRect, accent: NSColor) {
  //   let label = "Capture"
  //   let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
  //   let attrs: [NSAttributedString.Key: Any] = [
  //     .font: font,
  //     .foregroundColor: NSColor.white
  //   ]
  //   let attrString = NSAttributedString(string: label, attributes: attrs)
  //   let textSize = attrString.size()
  //
  //   let iconW: CGFloat = 15
  //   let gap: CGFloat = 6
  //   let padH: CGFloat = 11
  //   let padV: CGFloat = 6
  //   let pillW = padH * 2 + iconW + gap + textSize.width
  //   let buttonH = max(textSize.height + padV * 2, 24)
  //   let margin: CGFloat = 8
  //   // Capture and cancel are placed as one block, so the edge-flipping below
  //   // can never leave the X off screen while Capture stays visible.
  //   let controlGap: CGFloat = 7
  //   let buttonW = pillW + controlGap + buttonH
  //
  //   // Below the selection by default, above it when that would run off the
  //   // bottom, and pulled inside when the selection reaches both edges.
  //   var y = selRect.minY - buttonH - margin
  //   if y < 4 {
  //     y = selRect.maxY + margin
  //   }
  //   if y + buttonH > bounds.height - 4 {
  //     y = max(4, selRect.minY + margin)
  //   }
  //   var x = selRect.maxX - buttonW
  //   if x < 4 { x = 4 }
  //   if x + buttonW > bounds.width - 4 { x = bounds.width - buttonW - 4 }
  //
  //   let block = NSRect(x: x, y: y, width: buttonW, height: buttonH)
  //   let rect = NSRect(x: block.minX, y: block.minY, width: pillW, height: buttonH)
  //   captureButtonRect = rect
  //   cancelButtonRect = NSRect(
  //     x: block.maxX - buttonH,
  //     y: block.minY,
  //     width: buttonH,
  //     height: buttonH
  //   )
  //
  //   let path = NSBezierPath(roundedRect: rect, xRadius: buttonH / 2, yRadius: buttonH / 2)
  //   (captureButtonHot ? accent.blended(withFraction: 0.35, of: crema) ?? accent : accent).setFill()
  //   path.fill()
  //   NSColor(white: 1.0, alpha: 0.35).setStroke()
  //   path.lineWidth = 1
  //   path.stroke()
  //
  //   drawCameraGlyph(
  //     in: NSRect(x: rect.minX + padH, y: rect.midY - 5.5, width: iconW, height: 11)
  //   )
  //   attrString.draw(
  //     at: NSPoint(x: rect.minX + padH + iconW + gap, y: rect.midY - textSize.height / 2)
  //   )
  //
  //   drawCancelButton(in: cancelButtonRect, accent: accent)
  // }
  private func drawCaptureButton(for selRect: NSRect, accent: NSColor) {
    let label = "Capture"
    let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
    let attrs: [NSAttributedString.Key: Any] = [
      .font: font,
      .foregroundColor: NSColor.white
    ]
    let attrString = NSAttributedString(string: label, attributes: attrs)
    let textSize = attrString.size()

    let iconW: CGFloat = 15
    let gap: CGFloat = 6
    let padH: CGFloat = 11
    let padV: CGFloat = 6
    let pillW = padH * 2 + iconW + gap + textSize.width
    let buttonH = max(textSize.height + padV * 2, 24)
    let margin: CGFloat = 8
    let controlGap: CGFloat = 7

    // Gene - Oct, 30, 2026: Switched off Panoramic button from selection overlay for beta testing.
    // Old implementation:
    // // Panoramic button metrics
    // let panoLabel = "Panoramic"
    // let panoAttrString = NSAttributedString(string: panoLabel, attributes: attrs)
    // let panoTextSize = panoAttrString.size()
    // let panoPillW = padH * 2 + iconW + gap + panoTextSize.width
    //
    // // Total width: [Capture] + [Panoramic] + [Cancel (X)]
    // let buttonW = pillW + controlGap + panoPillW + controlGap + buttonH
    //
    // // Below the selection by default, above it when that would run off the
    // // bottom, and pulled inside when the selection reaches both edges.
    // var y = selRect.minY - buttonH - margin
    // if y < 4 {
    //   y = selRect.maxY + margin
    // }
    // if y + buttonH > bounds.height - 4 {
    //   y = max(4, selRect.minY + margin)
    // }
    // var x = selRect.maxX - buttonW
    // if x < 4 { x = 4 }
    // if x + buttonW > bounds.width - 4 { x = bounds.width - buttonW - 4 }
    //
    // let block = NSRect(x: x, y: y, width: buttonW, height: buttonH)
    // let captureRect = NSRect(x: block.minX, y: block.minY, width: pillW, height: buttonH)
    // captureButtonRect = captureRect
    //
    // let panoRect = NSRect(x: block.minX + pillW + controlGap, y: block.minY, width: panoPillW, height: buttonH)
    // panoramicButtonRect = panoRect
    //
    // cancelButtonRect = NSRect(
    //   x: block.maxX - buttonH,
    //   y: block.minY,
    //   width: buttonH,
    //   height: buttonH
    // )
    //
    // // 1. Draw Capture button
    // let capturePath = NSBezierPath(roundedRect: captureRect, xRadius: buttonH / 2, yRadius: buttonH / 2)
    // (captureButtonHot ? accent.blended(withFraction: 0.35, of: crema) ?? accent : accent).setFill()
    // capturePath.fill()
    // NSColor(white: 1.0, alpha: 0.35).setStroke()
    // capturePath.lineWidth = 1
    // capturePath.stroke()
    //
    // drawCameraGlyph(
    //   in: NSRect(x: captureRect.minX + padH, y: captureRect.midY - 5.5, width: iconW, height: 11)
    // )
    // attrString.draw(
    //   at: NSPoint(x: captureRect.minX + padH + iconW + gap, y: captureRect.midY - textSize.height / 2)
    // )
    //
    // // 2. Draw Panoramic button beside Capture
    // let panoPath = NSBezierPath(roundedRect: panoRect, xRadius: buttonH / 2, yRadius: buttonH / 2)
    // (panoramicButtonHot ? accent.blended(withFraction: 0.35, of: crema) ?? accent : accent).setFill()
    // panoPath.fill()
    // NSColor(white: 1.0, alpha: 0.35).setStroke()
    // panoPath.lineWidth = 1
    // panoPath.stroke()
    //
    // drawPanoramicGlyph(
    //   in: NSRect(x: panoRect.minX + padH, y: panoRect.midY - 5.5, width: iconW, height: 11)
    // )
    // panoAttrString.draw(
    //   at: NSPoint(x: panoRect.minX + padH + iconW + gap, y: panoRect.midY - panoTextSize.height / 2)
    // )
    //
    // // 3. Draw Cancel (X) button
    // drawCancelButton(in: cancelButtonRect, accent: accent)

    // Gene - Nov, 08, 2026: Placed [Capture] + [Record] + [Cancel (X)] as one unified control block.
    // Gene - Nov, 13, 2026: Relabel [Video] selector with video glyph, center horizontally above Dock on full-display selection, and clear stale record toolbar rects.
    // Old implementation:
    // // Capture and cancel are placed as one block: [Capture] + [Cancel (X)]
    // let buttonW = pillW + controlGap + buttonH
    // let recLabel = "Record"
    // let recAttrString = NSAttributedString(string: recLabel, attributes: attrs)
    // let recTextSize = recAttrString.size()
    // let recPillW = padH * 2 + iconW + gap + recTextSize.width
    //
    // let buttonW = pillW + controlGap + recPillW + controlGap + buttonH
    //
    // // Below the selection by default, above it when that would run off the
    // // bottom, and pulled inside when the selection reaches both edges.
    // var y = selRect.minY - buttonH - margin
    // if y < 4 {
    //   y = selRect.maxY + margin
    // }
    // if y + buttonH > bounds.height - 4 {
    //   y = max(4, selRect.minY + margin)
    // }
    // var x = selRect.maxX - buttonW
    // if x < 4 { x = 4 }
    // if x + buttonW > bounds.width - 4 { x = bounds.width - buttonW - 4 }
    //
    // let block = NSRect(x: x, y: y, width: buttonW, height: buttonH)
    // let captureRect = NSRect(x: block.minX, y: block.minY, width: pillW, height: buttonH)
    // captureButtonRect = captureRect
    // panoramicButtonRect = .zero
    //
    // let recRect = NSRect(x: block.minX + pillW + controlGap, y: block.minY, width: recPillW, height: buttonH)
    // recordButtonRect = recRect
    //
    // cancelButtonRect = NSRect(
    //   x: block.maxX - buttonH,
    //   y: block.minY,
    //   width: buttonH,
    //   height: buttonH
    // )
    //
    // // 1. Draw Capture button
    // let capturePath = NSBezierPath(roundedRect: captureRect, xRadius: buttonH / 2, yRadius: buttonH / 2)
    // (captureButtonHot ? accent.blended(withFraction: 0.35, of: crema) ?? accent : accent).setFill()
    // capturePath.fill()
    // NSColor(white: 1.0, alpha: 0.35).setStroke()
    // capturePath.lineWidth = 1
    // capturePath.stroke()
    //
    // drawCameraGlyph(
    //   in: NSRect(x: captureRect.minX + padH, y: captureRect.midY - 5.5, width: iconW, height: 11)
    // )
    // attrString.draw(
    //   at: NSPoint(x: captureRect.minX + padH + iconW + gap, y: captureRect.midY - textSize.height / 2)
    // )
    //
    // // 2. Draw Record button beside Capture
    // let recPath = NSBezierPath(roundedRect: recRect, xRadius: buttonH / 2, yRadius: buttonH / 2)
    // (recordButtonHot ? crimson.blended(withFraction: 0.25, of: NSColor.white) ?? crimson : crimson).setFill()
    // recPath.fill()
    // NSColor(white: 1.0, alpha: 0.35).setStroke()
    // recPath.lineWidth = 1
    // recPath.stroke()
    //
    // let dotR: CGFloat = 9.0
    // let dotRect = NSRect(x: recRect.minX + padH + (iconW - dotR) / 2, y: recRect.midY - dotR / 2, width: dotR, height: dotR)
    // NSColor.white.setFill()
    // NSBezierPath(ovalIn: dotRect).fill()
    //
    // recAttrString.draw(
    //   at: NSPoint(x: recRect.minX + padH + iconW + gap, y: recRect.midY - recTextSize.height / 2)
    // )
    //
    // // 3. Draw Cancel (X) button
    // drawCancelButton(in: cancelButtonRect, accent: accent)
    // Gene - Nov, 20, 2026: Re-enabled [Scroll] pill button ([Capture] | [Video] | [Scroll] | [X]) in selection overlay toolbar.
    // Old implementation:
    // clearToolbarRects()
    // let recLabel = "Video"
    // let recAttrString = NSAttributedString(string: recLabel, attributes: attrs)
    // let recTextSize = recAttrString.size()
    // let recPillW = padH * 2 + iconW + gap + recTextSize.width
    //
    // let buttonW = pillW + controlGap + recPillW + controlGap + buttonH
    // ...
    // let captureRect = NSRect(x: block.minX, y: block.minY, width: pillW, height: buttonH)
    // captureButtonRect = captureRect
    // panoramicButtonRect = .zero
    //
    // let recRect = NSRect(x: block.minX + pillW + controlGap, y: block.minY, width: recPillW, height: buttonH)
    // recordButtonRect = recRect
    //
    // cancelButtonRect = NSRect(
    //   x: block.maxX - buttonH,
    //   y: block.minY,
    //   width: buttonH,
    //   height: buttonH
    // )
    clearToolbarRects()
    let recLabel = "Video"
    let recAttrString = NSAttributedString(string: recLabel, attributes: attrs)
    let recTextSize = recAttrString.size()
    let recPillW = padH * 2 + iconW + gap + recTextSize.width

    // Gene - Nov, 24, 2026: Highlight primary "Start Scroll" button when initialMode == "scrolling".
    // Old implementation:
    // let scrollLabel = "Scroll"
    let scrollLabel = initialMode == "scrolling" ? "Start Scroll" : "Scroll"
    let scrollAttrString = NSAttributedString(string: scrollLabel, attributes: attrs)
    let scrollTextSize = scrollAttrString.size()
    let scrollPillW = padH * 2 + iconW + gap + scrollTextSize.width

    let buttonW = pillW + controlGap + recPillW + controlGap + scrollPillW + controlGap + buttonH
    let isFullDisplay = abs(selRect.width - bounds.width) < 4 && abs(selRect.height - bounds.height) < 4

    var y: CGFloat
    var x: CGFloat
    if isFullDisplay {
      let preferredY = min(CGFloat(84), max(CGFloat(12), bounds.height * 0.16))
      y = min(max(8, bounds.height - buttonH - 12), preferredY)
      x = max(4, min(bounds.width - buttonW - 4, (bounds.width - buttonW) / 2))
    } else {
      // Below the selection by default, above it when that would run off the
      // bottom, and pulled inside when the selection reaches both edges.
      y = selRect.minY - buttonH - margin
      if y < 4 {
        y = selRect.maxY + margin
      }
      if y + buttonH > bounds.height - 4 {
        y = max(4, selRect.minY + margin)
      }
      x = selRect.maxX - buttonW
      if x < 4 { x = 4 }
      if x + buttonW > bounds.width - 4 { x = bounds.width - buttonW - 4 }
    }

    let block = NSRect(x: x, y: y, width: buttonW, height: buttonH)
    if isFullDisplay {
      let backdropPill = block.insetBy(dx: -8, dy: -6).intersection(bounds.insetBy(dx: 2, dy: 2))
      let trayPath = NSBezierPath(
        roundedRect: backdropPill,
        xRadius: backdropPill.height / 2,
        yRadius: backdropPill.height / 2
      )
      bean.setFill()
      trayPath.fill()
      NSColor(white: 1.0, alpha: 0.22).setStroke()
      trayPath.lineWidth = 1
      trayPath.stroke()
    }

    let captureRect = NSRect(x: block.minX, y: block.minY, width: pillW, height: buttonH)
    captureButtonRect = captureRect

    let recRect = NSRect(x: captureRect.maxX + controlGap, y: block.minY, width: recPillW, height: buttonH)
    recordButtonRect = recRect

    let scrollRect = NSRect(x: recRect.maxX + controlGap, y: block.minY, width: scrollPillW, height: buttonH)
    panoramicButtonRect = scrollRect

    cancelButtonRect = NSRect(
      x: block.maxX - buttonH,
      y: block.minY,
      width: buttonH,
      height: buttonH
    )

    // 1. Draw Capture button
    let neutralPillFill = NSColor(red: 0.24, green: 0.20, blue: 0.17, alpha: 0.96)
    let capturePath = NSBezierPath(roundedRect: captureRect, xRadius: buttonH / 2, yRadius: buttonH / 2)
    let captureBaseFill = initialMode == "scrolling" ? neutralPillFill : accent
    (captureButtonHot ? accent.blended(withFraction: 0.35, of: crema) ?? accent : captureBaseFill).setFill()
    capturePath.fill()
    NSColor(white: 1.0, alpha: 0.35).setStroke()
    capturePath.lineWidth = 1
    capturePath.stroke()

    drawCameraGlyph(
      in: NSRect(x: captureRect.minX + padH, y: captureRect.midY - 5.5, width: iconW, height: 11)
    )
    attrString.draw(
      at: NSPoint(x: captureRect.minX + padH + iconW + gap, y: captureRect.midY - textSize.height / 2)
    )

    // 2. Draw Video button beside Capture
    let recPath = NSBezierPath(roundedRect: recRect, xRadius: buttonH / 2, yRadius: buttonH / 2)
    (recordButtonHot ? crimson.blended(withFraction: 0.25, of: NSColor.white) ?? crimson : crimson).setFill()
    recPath.fill()
    NSColor(white: 1.0, alpha: 0.35).setStroke()
    recPath.lineWidth = 1
    recPath.stroke()

    drawVideoGlyph(
      in: NSRect(x: recRect.minX + padH, y: recRect.midY - 5.0, width: iconW, height: 10)
    )

    recAttrString.draw(
      at: NSPoint(x: recRect.minX + padH + iconW + gap, y: recRect.midY - recTextSize.height / 2)
    )

    // 3. Draw Scroll button beside Video
    let scrollPath = NSBezierPath(roundedRect: scrollRect, xRadius: buttonH / 2, yRadius: buttonH / 2)
    let scrollFill = initialMode == "scrolling" ? accent : neutralPillFill
    (panoramicButtonHot ? accent.blended(withFraction: 0.35, of: crema) ?? accent : scrollFill).setFill()
    scrollPath.fill()
    NSColor(white: 1.0, alpha: 0.35).setStroke()
    scrollPath.lineWidth = 1
    scrollPath.stroke()

    drawPanoramicGlyph(
      in: NSRect(x: scrollRect.minX + padH, y: scrollRect.midY - 5.5, width: iconW, height: 11)
    )
    scrollAttrString.draw(
      at: NSPoint(x: scrollRect.minX + padH + iconW + gap, y: scrollRect.midY - scrollTextSize.height / 2)
    )

    // 4. Draw Cancel (X) button
    drawCancelButton(in: cancelButtonRect, accent: accent)
  }

  // Gene - Nov, 13, 2026: Vector camcorder glyph for the Capture / Video selector pill.
  private func drawVideoGlyph(in rect: NSRect) {
    NSColor.white.setFill()
    let bodyW = rect.width * 0.66
    let body = NSBezierPath(
      roundedRect: NSRect(x: rect.minX, y: rect.minY, width: bodyW, height: rect.height),
      xRadius: 2,
      yRadius: 2
    )
    body.fill()

    let lens = NSBezierPath()
    lens.move(to: NSPoint(x: rect.minX + bodyW + 1, y: rect.midY - rect.height * 0.22))
    lens.line(to: NSPoint(x: rect.maxX, y: rect.minY + 1))
    lens.line(to: NSPoint(x: rect.maxX, y: rect.maxY - 1))
    lens.line(to: NSPoint(x: rect.minX + bodyW + 1, y: rect.midY + rect.height * 0.22))
    lens.close()
    lens.fill()
  }

  // Gene - Oct, 27, 2026: Glyph for Panoramic / Scrolling capture button.
  private func drawPanoramicGlyph(in rect: NSRect) {
    NSColor.white.setStroke()
    let path = NSBezierPath()
    let midX = rect.midX
    let midY = rect.midY
    let arrowW: CGFloat = 3.5
    let arrowH: CGFloat = 3.0

    // Up arrow
    path.move(to: NSPoint(x: midX - arrowW, y: midY + 1))
    path.line(to: NSPoint(x: midX, y: midY + 1 + arrowH))
    path.line(to: NSPoint(x: midX + arrowW, y: midY + 1))

    // Down arrow
    path.move(to: NSPoint(x: midX - arrowW, y: midY - 1))
    path.line(to: NSPoint(x: midX, y: midY - 1 - arrowH))
    path.line(to: NSPoint(x: midX + arrowW, y: midY - 1))

    path.lineWidth = 1.4
    path.lineCapStyle = .round
    path.lineJoinStyle = .round
    path.stroke()
  }

  /// The way out, drawn quieter than Capture: this is the escape hatch, not
  /// the thing to reach for.
  private func drawCancelButton(in rect: NSRect, accent: NSColor) {
    let path = NSBezierPath(ovalIn: rect)
    (cancelButtonHot ? accent : bean).setFill()
    path.fill()
    NSColor(white: 1.0, alpha: 0.35).setStroke()
    path.lineWidth = 1
    path.stroke()

    let inset = rect.width * 0.32
    let box = rect.insetBy(dx: inset, dy: inset)
    let cross = NSBezierPath()
    cross.move(to: NSPoint(x: box.minX, y: box.minY))
    cross.line(to: NSPoint(x: box.maxX, y: box.maxY))
    cross.move(to: NSPoint(x: box.minX, y: box.maxY))
    cross.line(to: NSPoint(x: box.maxX, y: box.minY))
    cross.lineWidth = 1.8
    cross.lineCapStyle = .round
    NSColor.white.setStroke()
    cross.stroke()
  }

  /// A small camera outline, drawn rather than pulled from SF Symbols so the
  /// button renders identically regardless of symbol availability or weight.
  private func drawCameraGlyph(in rect: NSRect) {
    NSColor.white.setStroke()

    let body = NSBezierPath(
      roundedRect: NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - 2),
      xRadius: 2,
      yRadius: 2
    )
    body.lineWidth = 1.4
    body.stroke()

    let bumpW = rect.width * 0.34
    let bump = NSBezierPath(
      roundedRect: NSRect(
        x: rect.midX - bumpW / 2,
        y: rect.maxY - 3,
        width: bumpW,
        height: 3
      ),
      xRadius: 1,
      yRadius: 1
    )
    bump.lineWidth = 1.4
    bump.stroke()

    let lensD = rect.height * 0.46
    let lens = NSBezierPath(
      ovalIn: NSRect(
        x: rect.midX - lensD / 2,
        y: rect.midY - lensD / 2 - 1,
        width: lensD,
        height: lensD
      )
    )
    lens.lineWidth = 1.4
    lens.stroke()
  }

  /// Button geometry, for the behaviour harness in
  /// `tool/capture_overlay_harness`. Both are computed during `draw`, so a
  /// caller has to render the view before reading them.
  var captureButtonRectForTesting: NSRect { captureButtonRect }
  var recordButtonRectForTesting: NSRect { recordButtonRect }
  // Gene - Nov, 20, 2026: Expose panoramicButtonRectForTesting alongside Capture and Video controls.
  var panoramicButtonRectForTesting: NSRect { panoramicButtonRect }
  var cancelButtonRectForTesting: NSRect { cancelButtonRect }
  var currentModeForTesting: String { initialMode }

  private func normalizedRect(from p1: NSPoint, to p2: NSPoint) -> NSRect {
    let x = min(p1.x, p2.x)
    let y = min(p1.y, p2.y)
    let w = abs(p1.x - p2.x)
    let h = abs(p1.y - p2.y)
    return NSRect(x: x, y: y, width: w, height: h)
  }
}

// MARK: - Native Floating Scrolling Capture HUD & Guide Frame

// Gene - Oct, 27, 2026: Native floating HUD and viewport outline classes for panoramic scrolling capture.

private class ScrollingGuideWindow: NSPanel {
  init(contentRect: NSRect) {
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .floating
    self.hasShadow = false
    self.ignoresMouseEvents = true
    self.hidesOnDeactivate = false
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    let view = ScrollingGuideView(frame: NSRect(origin: .zero, size: contentRect.size))
    self.contentView = view
    // Gene - Nov, 13, 2026: Apply explicit contentRect frame so multi-monitor guide overlays aren't clamped to main display.
    self.setFrame(contentRect, display: true)
  }

  // Gene - Nov, 13, 2026: Bypass AppKit constrainFrameRect for secondary-monitor guide frames.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  override var canBecomeKey: Bool { return false }
  override var canBecomeMain: Bool { return false }
}

private class ScrollingGuideView: NSView {
  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 4, yRadius: 4)
    path.lineWidth = 2.0
    NSColor(red: 0.435, green: 0.306, blue: 0.216, alpha: 0.9).setStroke()
    path.stroke()

    let outerPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
    outerPath.lineWidth = 1.0
    NSColor.white.withAlphaComponent(0.6).setStroke()
    outerPath.stroke()
  }
}

private class ScrollingHudWindow: NSPanel {
  init(
    contentRect: NSRect,
    onDone: @escaping () -> Void,
    onCancel: @escaping () -> Void
  ) {
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .floating
    self.hasShadow = true
    self.ignoresMouseEvents = false
    self.acceptsMouseMovedEvents = true
    self.hidesOnDeactivate = false
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    let view = ScrollingHudView(
      frame: NSRect(origin: .zero, size: contentRect.size),
      onDone: onDone,
      onCancel: onCancel
    )
    self.contentView = view
  }

  override var canBecomeKey: Bool { return true }
  override var canBecomeMain: Bool { return false }
}

private class ScrollingHudView: NSView {
  private let onDone: () -> Void
  private let onCancel: () -> Void

  private var height: Int = 0
  private var frameCount: Int = 1
  private var doneHot = false
  private var cancelHot = false

  private var doneRect: NSRect = .zero
  private var cancelRect: NSRect = .zero

  private let bean = NSColor(red: 0.11, green: 0.075, blue: 0.05, alpha: 0.94)
  private let coffee = NSColor(red: 0.435, green: 0.306, blue: 0.216, alpha: 1.0)
  private let crema = NSColor(red: 0.784, green: 0.635, blue: 0.478, alpha: 1.0)

  init(frame: NSRect, onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
    self.onDone = onDone
    self.onCancel = onCancel
    super.init(frame: frame)
    self.wantsLayer = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func update(height: Int, frameCount: Int) {
    self.height = height
    self.frameCount = frameCount
    self.needsDisplay = true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas {
      removeTrackingArea(area)
    }
    addTrackingArea(
      NSTrackingArea(
        rect: bounds,
        options: [.activeAlways, .mouseMoved, .inVisibleRect],
        owner: self,
        userInfo: nil
      )
    )
  }

  override func mouseMoved(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let dHot = !doneRect.isEmpty && doneRect.contains(point)
    let cHot = !cancelRect.isEmpty && cancelRect.contains(point)
    if dHot != doneHot || cHot != cancelHot {
      doneHot = dHot
      cancelHot = cHot
      needsDisplay = true
    }
  }

  override func resetCursorRects() {
    if !doneRect.isEmpty {
      addCursorRect(doneRect, cursor: .pointingHand)
    }
    if !cancelRect.isEmpty {
      addCursorRect(cancelRect, cursor: .pointingHand)
    }
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if !doneRect.isEmpty && doneRect.contains(point) {
      onDone()
      return
    }
    if !cancelRect.isEmpty && cancelRect.contains(point) {
      onCancel()
      return
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)

    // Pill container background
    let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
    bean.setFill()
    bgPath.fill()
    NSColor(white: 1.0, alpha: 0.25).setStroke()
    bgPath.lineWidth = 1.0
    bgPath.stroke()

    let midY = bounds.midY

    // 1. Red recording dot
    let dotD: CGFloat = 8
    let dotRect = NSRect(x: 14, y: midY - dotD / 2, width: dotD, height: dotD)
    let dotPath = NSBezierPath(ovalIn: dotRect)
    NSColor(red: 0.95, green: 0.26, blue: 0.21, alpha: 1.0).setFill()
    dotPath.fill()

    // 2. Height text
    let heightStr = "\(height) px"
    let heightAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .bold),
      .foregroundColor: NSColor.white
    ]
    let heightAttrStr = NSAttributedString(string: heightStr, attributes: heightAttrs)
    let heightSize = heightAttrStr.size()
    heightAttrStr.draw(at: NSPoint(x: 28, y: midY - heightSize.height / 2))

    // 3. Frames text
    let framesStr = "(\(frameCount) \(frameCount == 1 ? "frame" : "frames"))"
    let framesAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11, weight: .regular),
      .foregroundColor: NSColor(white: 1.0, alpha: 0.65)
    ]
    let framesAttrStr = NSAttributedString(string: framesStr, attributes: framesAttrs)
    let framesSize = framesAttrStr.size()
    let framesX = 28 + heightSize.width + 5
    framesAttrStr.draw(at: NSPoint(x: framesX, y: midY - framesSize.height / 2))

    // 4. Cancel (X) button at right
    let cancelD: CGFloat = 24
    let cancelX = bounds.maxX - cancelD - 7
    cancelRect = NSRect(x: cancelX, y: midY - cancelD / 2, width: cancelD, height: cancelD)
    let cancelPath = NSBezierPath(ovalIn: cancelRect)
    (cancelHot ? coffee : NSColor(white: 1.0, alpha: 0.15)).setFill()
    cancelPath.fill()
    NSColor(white: 1.0, alpha: 0.3).setStroke()
    cancelPath.lineWidth = 1.0
    cancelPath.stroke()

    // Draw X
    let inset = cancelD * 0.32
    let xBox = cancelRect.insetBy(dx: inset, dy: inset)
    let cross = NSBezierPath()
    cross.move(to: NSPoint(x: xBox.minX, y: xBox.minY))
    cross.line(to: NSPoint(x: xBox.maxX, y: xBox.maxY))
    cross.move(to: NSPoint(x: xBox.minX, y: xBox.maxY))
    cross.line(to: NSPoint(x: xBox.maxX, y: xBox.minY))
    cross.lineWidth = 1.6
    cross.lineCapStyle = .round
    NSColor.white.setStroke()
    cross.stroke()

    // 5. Done button
    let doneH: CGFloat = 26
    let doneW: CGFloat = 72
    let doneX = cancelX - doneW - 6
    doneRect = NSRect(x: doneX, y: midY - doneH / 2, width: doneW, height: doneH)
    let donePath = NSBezierPath(roundedRect: doneRect, xRadius: doneH / 2, yRadius: doneH / 2)
    (doneHot ? coffee.blended(withFraction: 0.35, of: crema) ?? coffee : coffee).setFill()
    donePath.fill()
    NSColor(white: 1.0, alpha: 0.35).setStroke()
    donePath.lineWidth = 1.0
    donePath.stroke()

    // Checkmark icon + "Done"
    let checkmark = NSBezierPath()
    let checkX = doneRect.minX + 9
    checkmark.move(to: NSPoint(x: checkX, y: midY))
    checkmark.line(to: NSPoint(x: checkX + 3.5, y: midY - 3.5))
    checkmark.line(to: NSPoint(x: checkX + 9, y: midY + 4))
    checkmark.lineWidth = 1.6
    checkmark.lineCapStyle = .round
    checkmark.lineJoinStyle = .round
    NSColor.white.setStroke()
    checkmark.stroke()

    let doneLabel = "Done"
    let doneAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
      .foregroundColor: NSColor.white
    ]
    let doneAttrStr = NSAttributedString(string: doneLabel, attributes: doneAttrs)
    let doneSize = doneAttrStr.size()
    doneAttrStr.draw(at: NSPoint(x: checkX + 13, y: midY - doneSize.height / 2))
  }
}

// MARK: - Native Screen Recording Session & HUD (AVAssetWriter H.264 MP4)

// Gene - Nov, 08, 2026: Added MacScreenRecordingSession, RecordingHudWindow, and RecordingHudView for whole-screen and area H.264 MP4 recording.
// Gene - Nov, 13, 2026: Replaced CGWindowListCreateImage timer recorder and non-draggable HUD with ScreenCaptureKit SCStream, MacAudioMixer, CountdownOverlayWindow, ClickHighlightOverlayWindow, draggable RecordingHudWindow, and MacVideoTexturePlayer (FlutterTexture).
/*
private final class MacScreenRecordingSession {
  let targetPath: String
  let thumbnailPath: String
  let pointRect: CGRect
  let scale: CGFloat
  let fps: Int
  let recordAudio: Bool
  let onTick: (Int, Bool) -> Void

  private let writerQueue = DispatchQueue(label: "com.snipsnap.screenrecorder.writer", qos: .userInteractive)
  private var assetWriter: AVAssetWriter?
  private var videoInput: AVAssetWriterInput?
  private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
  private var timer: DispatchSourceTimer?

  private(set) var isPaused: Bool = false
  private var isStopped: Bool = false
  private var startTimestampNs: UInt64 = 0
  private var pauseStartNs: UInt64 = 0
  private var totalPausedNs: UInt64 = 0
  private var frameIndex: Int64 = 0
  private var wroteThumbnail: Bool = false
  private(set) var pixelWidth: Int = 0
  private(set) var pixelHeight: Int = 0

  init(
    targetPath: String,
    thumbnailPath: String,
    pointRect: CGRect,
    scale: CGFloat,
    fps: Int,
    recordAudio: Bool,
    onTick: @escaping (Int, Bool) -> Void
  ) {
    self.targetPath = targetPath
    self.thumbnailPath = thumbnailPath
    self.pointRect = pointRect
    self.scale = scale
    self.fps = fps
    self.recordAudio = recordAudio
    self.onTick = onTick
    let rawW = max(64, Int((pointRect.width * scale).rounded()))
    let rawH = max(64, Int((pointRect.height * scale).rounded()))
    self.pixelWidth = rawW & ~1
    self.pixelHeight = rawH & ~1
  }

  func start() -> Bool {
    let url = URL(fileURLWithPath: targetPath)
    try? FileManager.default.removeItem(at: url)

    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
      return false
    }

    let bitrate = max(2_500_000, pixelWidth * pixelHeight * 4)
    let compressionProps: [String: Any] = [
      AVVideoAverageBitRateKey: bitrate,
      AVVideoMaxKeyFrameIntervalKey: fps * 2,
      AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
    ]
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: pixelWidth,
      AVVideoHeightKey: pixelHeight,
      AVVideoCompressionPropertiesKey: compressionProps
    ]

    let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    input.expectsMediaDataInRealTime = true

    let sourceBufferAttributes: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: pixelWidth,
      kCVPixelBufferHeightKey as String: pixelHeight,
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
    ]

    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: sourceBufferAttributes
    )

    guard writer.canAdd(input) else {
      return false
    }
    writer.add(input)

    guard writer.startWriting() else {
      return false
    }
    writer.startSession(atSourceTime: .zero)

    self.assetWriter = writer
    self.videoInput = input
    self.pixelBufferAdaptor = adaptor
    self.startTimestampNs = DispatchTime.now().uptimeNanoseconds

    let timerSource = DispatchSource.makeTimerSource(queue: writerQueue)
    let intervalNs = UInt64(1_000_000_000 / max(15, fps))
    timerSource.schedule(deadline: .now(), repeating: .nanoseconds(Int(intervalNs)), leeway: .milliseconds(2))
    timerSource.setEventHandler { [weak self] in
      self?.captureTick()
    }
    self.timer = timerSource
    timerSource.resume()
    return true
  }

  func pause() {
    writerQueue.async { [weak self] in
      guard let self = self, !self.isPaused, !self.isStopped else { return }
      self.isPaused = true
      self.pauseStartNs = DispatchTime.now().uptimeNanoseconds
      self.onTick(self.currentElapsedMs(), true)
    }
  }

  func resume() {
    writerQueue.async { [weak self] in
      guard let self = self, self.isPaused, !self.isStopped else { return }
      let now = DispatchTime.now().uptimeNanoseconds
      if now > self.pauseStartNs {
        self.totalPausedNs += (now - self.pauseStartNs)
      }
      self.isPaused = false
      self.onTick(self.currentElapsedMs(), false)
    }
  }

  func currentElapsedMs() -> Int {
    let now = DispatchTime.now().uptimeNanoseconds
    let effectiveNow = isPaused ? pauseStartNs : now
    guard effectiveNow > startTimestampNs + totalPausedNs else { return 0 }
    return Int((effectiveNow - startTimestampNs - totalPausedNs) / 1_000_000)
  }

  private func captureTick() {
    guard !isStopped else { return }
    let elapsed = currentElapsedMs()
    onTick(elapsed, isPaused)
    if isPaused { return }

    guard
      let input = videoInput,
      let adaptor = pixelBufferAdaptor,
      input.isReadyForMoreMediaData,
      let pool = adaptor.pixelBufferPool
    else {
      return
    }

    guard let cgImage = CGWindowListCreateImage(
      pointRect,
      .optionOnScreenOnly,
      kCGNullWindowID,
      .bestResolution
    ) else {
      return
    }

    if !wroteThumbnail && !thumbnailPath.isEmpty {
      wroteThumbnail = true
      let rep = NSBitmapImageRep(cgImage: cgImage)
      if let data = rep.representation(using: .png, properties: [:]) {
        try? data.write(to: URL(fileURLWithPath: thumbnailPath), options: .atomic)
      }
    }

    var pixelBufferOut: CVPixelBuffer?
    let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBufferOut)
    guard status == kCVReturnSuccess, let pixelBuffer = pixelBufferOut else {
      return
    }

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

    guard let baseAddress = CVPixelBufferGetBaseAddress(pixelBuffer) else {
      return
    }
    let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue

    if let context = CGContext(
      data: baseAddress,
      width: pixelWidth,
      height: pixelHeight,
      bitsPerComponent: 8,
      bytesPerRow: bytesPerRow,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    ) {
      context.interpolationQuality = .low
      context.draw(cgImage, in: CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
      let presentationTime = CMTime(value: Int64(elapsed), timescale: 1000)
      adaptor.append(pixelBuffer, withPresentationTime: presentationTime)
      frameIndex += 1
    }
  }

  func stop(cancel: Bool, completion: @escaping ([String: Any]?) -> Void) {
    writerQueue.async { [weak self] in
      guard let self = self else {
        completion(nil)
        return
      }
      if self.isStopped {
        completion(nil)
        return
      }
      self.isStopped = true
      let finalDurationMs = max(100, self.currentElapsedMs())

      self.timer?.cancel()
      self.timer = nil

      guard let writer = self.assetWriter, let input = self.videoInput else {
        completion(nil)
        return
      }

      if cancel {
        writer.cancelWriting()
        try? FileManager.default.removeItem(atPath: self.targetPath)
        if !self.thumbnailPath.isEmpty {
          try? FileManager.default.removeItem(atPath: self.thumbnailPath)
        }
        completion(nil)
        return
      }

      input.markAsFinished()
      writer.finishWriting {
        let info: [String: Any] = [
          "filePath": self.targetPath,
          "thumbnailPath": self.thumbnailPath,
          "durationMs": finalDurationMs,
          "width": self.pixelWidth,
          "height": self.pixelHeight,
          "hasAudio": self.recordAudio
        ]
        completion(info)
      }
    }
  }
}

private class RecordingHudWindow: NSPanel {
  init(
    contentRect: NSRect,
    onTogglePause: @escaping () -> Void,
    onStop: @escaping () -> Void,
    onCancel: @escaping () -> Void
  ) {
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .floating
    self.hasShadow = true
    self.ignoresMouseEvents = false
    self.acceptsMouseMovedEvents = true
    self.hidesOnDeactivate = false
    self.sharingType = .none
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    let view = RecordingHudView(
      frame: NSRect(origin: .zero, size: contentRect.size),
      onTogglePause: onTogglePause,
      onStop: onStop,
      onCancel: onCancel
    )
    self.contentView = view
  }

  override var canBecomeKey: Bool { return true }
  override var canBecomeMain: Bool { return false }
}

private class RecordingHudView: NSView {
  private let onTogglePause: () -> Void
  private let onStop: () -> Void
  private let onCancel: () -> Void

  private var elapsedMs: Int = 0
  private var isPaused: Bool = false
  private var pauseHot: Bool = false
  private var stopHot: Bool = false
  private var cancelHot: Bool = false

  private var pauseRect: NSRect = .zero
  private var stopRect: NSRect = .zero
  private var cancelRect: NSRect = .zero

  private let bean = NSColor(red: 0.11, green: 0.075, blue: 0.05, alpha: 0.94)
  private let coffee = NSColor(red: 0.435, green: 0.306, blue: 0.216, alpha: 1.0)
  private let recordRed = NSColor(red: 0.85, green: 0.20, blue: 0.18, alpha: 1.0)

  init(
    frame: NSRect,
    onTogglePause: @escaping () -> Void,
    onStop: @escaping () -> Void,
    onCancel: @escaping () -> Void
  ) {
    self.onTogglePause = onTogglePause
    self.onStop = onStop
    self.onCancel = onCancel
    super.init(frame: frame)
    self.wantsLayer = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func update(elapsedMs: Int, isPaused: Bool) {
    self.elapsedMs = elapsedMs
    self.isPaused = isPaused
    self.needsDisplay = true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas {
      removeTrackingArea(area)
    }
    addTrackingArea(
      NSTrackingArea(
        rect: bounds,
        options: [.activeAlways, .mouseMoved, .inVisibleRect],
        owner: self,
        userInfo: nil
      )
    )
  }

  override func mouseMoved(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let pHot = !pauseRect.isEmpty && pauseRect.contains(point)
    let sHot = !stopRect.isEmpty && stopRect.contains(point)
    let cHot = !cancelRect.isEmpty && cancelRect.contains(point)
    if pHot != pauseHot || sHot != stopHot || cHot != cancelHot {
      pauseHot = pHot
      stopHot = sHot
      cancelHot = cHot
      needsDisplay = true
    }
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if !pauseRect.isEmpty && pauseRect.contains(point) {
      onTogglePause()
      return
    }
    if !stopRect.isEmpty && stopRect.contains(point) {
      onStop()
      return
    }
    if !cancelRect.isEmpty && cancelRect.contains(point) {
      onCancel()
      return
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)

    let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
    bean.setFill()
    bgPath.fill()
    NSColor(white: 1.0, alpha: 0.25).setStroke()
    bgPath.lineWidth = 1.0
    bgPath.stroke()

    let midY = bounds.midY

    // 1. Recording status dot
    let dotD: CGFloat = 9
    let dotRect = NSRect(x: 14, y: midY - dotD / 2, width: dotD, height: dotD)
    let dotPath = NSBezierPath(ovalIn: dotRect)
    (isPaused ? NSColor.systemOrange : recordRed).setFill()
    dotPath.fill()

    // 2. Formatted MM:SS timer
    let totalSecs = max(0, elapsedMs / 1000)
    let mins = totalSecs / 60
    let secs = totalSecs % 60
    let timeStr = String(format: "%02d:%02d", mins, secs) + (isPaused ? " (Paused)" : "")
    let timeAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .bold),
      .foregroundColor: NSColor.white
    ]
    let timeAttrStr = NSAttributedString(string: timeStr, attributes: timeAttrs)
    let timeSize = timeAttrStr.size()
    timeAttrStr.draw(at: NSPoint(x: 28, y: midY - timeSize.height / 2))

    // 3. Cancel (X) button at right
    let cancelD: CGFloat = 24
    let cancelX = bounds.maxX - cancelD - 8
    cancelRect = NSRect(x: cancelX, y: midY - cancelD / 2, width: cancelD, height: cancelD)
    let cancelPath = NSBezierPath(ovalIn: cancelRect)
    (cancelHot ? coffee : NSColor(white: 1.0, alpha: 0.15)).setFill()
    cancelPath.fill()
    let inset = cancelD * 0.32
    let xBox = cancelRect.insetBy(dx: inset, dy: inset)
    let cross = NSBezierPath()
    cross.move(to: NSPoint(x: xBox.minX, y: xBox.minY))
    cross.line(to: NSPoint(x: xBox.maxX, y: xBox.maxY))
    cross.move(to: NSPoint(x: xBox.minX, y: xBox.maxY))
    cross.line(to: NSPoint(x: xBox.maxX, y: xBox.minY))
    cross.lineWidth = 1.6
    cross.lineCapStyle = .round
    NSColor.white.setStroke()
    cross.stroke()

    // 4. Stop button
    let btnH: CGFloat = 26
    let stopW: CGFloat = 62
    let stopX = cancelX - stopW - 6
    stopRect = NSRect(x: stopX, y: midY - btnH / 2, width: stopW, height: btnH)
    let stopPath = NSBezierPath(roundedRect: stopRect, xRadius: btnH / 2, yRadius: btnH / 2)
    (stopHot ? recordRed.blended(withFraction: 0.25, of: .white) ?? recordRed : recordRed).setFill()
    stopPath.fill()
    let stopAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
      .foregroundColor: NSColor.white
    ]
    let stopStr = NSAttributedString(string: "■ Stop", attributes: stopAttrs)
    let stopSize = stopStr.size()
    stopStr.draw(at: NSPoint(x: stopRect.midX - stopSize.width / 2, y: midY - stopSize.height / 2))

    // 5. Pause / Resume button
    let pauseW: CGFloat = 68
    let pauseX = stopX - pauseW - 6
    pauseRect = NSRect(x: pauseX, y: midY - btnH / 2, width: pauseW, height: btnH)
    let pausePath = NSBezierPath(roundedRect: pauseRect, xRadius: btnH / 2, yRadius: btnH / 2)
    (pauseHot ? coffee : NSColor(white: 1.0, alpha: 0.16)).setFill()
    pausePath.fill()
    let pauseLabel = isPaused ? "▶ Resume" : "❚❚ Pause"
    let pauseStr = NSAttributedString(string: pauseLabel, attributes: stopAttrs)
    let pauseSize = pauseStr.size()
    pauseStr.draw(at: NSPoint(x: pauseRect.midX - pauseSize.width / 2, y: midY - pauseSize.height / 2))
  }
}
*/

// MARK: - Countdown & Click Highlight Overlays (Gene - Nov, 13, 2026)

private final class CountdownOverlayWindow: NSPanel {
  private let countdownView: CountdownOverlayView

  init(contentRect: NSRect, initialValue: Int) {
    let view = CountdownOverlayView(frame: NSRect(origin: .zero, size: contentRect.size), value: initialValue)
    self.countdownView = view
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .screenSaver
    self.hasShadow = true
    self.ignoresMouseEvents = true
    self.hidesOnDeactivate = false
    self.sharingType = .none
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    self.contentView = view
    // Gene - Nov, 13, 2026: Apply explicit contentRect frame so 3-2-1 countdown appears centered on the selected secondary screen.
    self.setFrame(contentRect, display: true)
  }

  // Gene - Nov, 13, 2026: Bypass AppKit constrainFrameRect so countdown panel stays on target screen.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  func updateValue(_ val: Int) {
    countdownView.updateValue(val)
  }

  // Gene - Nov, 13, 2026: Allow non-activating countdown panel to become key so local Escape monitor receives Esc without Accessibility permission.
  // override var canBecomeKey: Bool { return false }
  override var canBecomeKey: Bool { return true }
  override var canBecomeMain: Bool { return false }
}

private final class CountdownOverlayView: NSView {
  private var value: Int
  private let bean = NSColor(red: 0.11, green: 0.075, blue: 0.05, alpha: 0.90)
  private let accent = NSColor(red: 0.85, green: 0.20, blue: 0.18, alpha: 1.0)

  init(frame: NSRect, value: Int) {
    self.value = value
    super.init(frame: frame)
    self.wantsLayer = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func updateValue(_ newValue: Int) {
    self.value = newValue
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let bg = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 24, yRadius: 24)
    bean.setFill()
    bg.fill()
    accent.withAlphaComponent(0.65).setStroke()
    bg.lineWidth = 2.5
    bg.stroke()

    let numStr = "\(value)"
    let numAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 72, weight: .bold),
      .foregroundColor: NSColor.white
    ]
    let numAttr = NSAttributedString(string: numStr, attributes: numAttrs)
    let numSz = numAttr.size()
    numAttr.draw(at: NSPoint(x: bounds.midX - numSz.width / 2, y: bounds.midY - numSz.height / 2 + 10))

    let subStr = "Esc to cancel"
    let subAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11, weight: .medium),
      .foregroundColor: NSColor(white: 1.0, alpha: 0.72)
    ]
    let subAttr = NSAttributedString(string: subStr, attributes: subAttrs)
    let subSz = subAttr.size()
    subAttr.draw(at: NSPoint(x: bounds.midX - subSz.width / 2, y: 14))
  }
}

private final class ClickHighlightOverlayWindow: NSPanel {
  private let hlView: ClickHighlightOverlayView
  private var globalMonitor: Any?
  private var localMonitor: Any?

  init(screen: NSScreen) {
    let view = ClickHighlightOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size), screenOrigin: screen.frame.origin)
    self.hlView = view
    super.init(
      contentRect: screen.frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .statusBar
    self.hasShadow = false
    self.ignoresMouseEvents = true
    self.hidesOnDeactivate = false
    self.sharingType = .readOnly
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    self.contentView = view
    // Gene - Nov, 13, 2026: Ensure click-highlight overlay stays on target secondary monitor.
    self.setFrame(screen.frame, display: true)

    self.globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
      self?.hlView.triggerPulse(atScreenPoint: NSEvent.mouseLocation)
    }
    self.localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] ev in
      self?.hlView.triggerPulse(atScreenPoint: NSEvent.mouseLocation)
      return ev
    }
  }

  func stopMonitoring() {
    if let gMon = globalMonitor {
      NSEvent.removeMonitor(gMon)
      globalMonitor = nil
    }
    if let lMon = localMonitor {
      NSEvent.removeMonitor(lMon)
      localMonitor = nil
    }
    hlView.stopTimer()
  }

  deinit {
    stopMonitoring()
  }

  // Gene - Nov, 13, 2026: Bypass AppKit constrainFrameRect for secondary-monitor click highlights.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  override var canBecomeKey: Bool { return false }
  override var canBecomeMain: Bool { return false }
}

private final class ClickHighlightOverlayView: NSView {
  private struct RingPulse {
    let center: NSPoint
    let startTime: CFTimeInterval
  }

  private let screenOrigin: NSPoint
  private var pulses: [RingPulse] = []
  private var animTimer: Timer?

  init(frame: NSRect, screenOrigin: NSPoint) {
    self.screenOrigin = screenOrigin
    super.init(frame: frame)
    self.wantsLayer = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func stopTimer() {
    animTimer?.invalidate()
    animTimer = nil
  }

  func triggerPulse(atScreenPoint pt: NSPoint) {
    let localPt = NSPoint(x: pt.x - screenOrigin.x, y: pt.y - screenOrigin.y)
    guard bounds.contains(localPt) else { return }
    DispatchQueue.main.async { [weak self] in
      guard let strongSelf = self else { return }
      strongSelf.pulses.append(RingPulse(center: localPt, startTime: CACurrentMediaTime()))
      if strongSelf.animTimer == nil {
        strongSelf.animTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
          self?.tickAnimation()
        }
      }
      strongSelf.needsDisplay = true
    }
  }

  private func tickAnimation() {
    let now = CACurrentMediaTime()
    pulses.removeAll { now - $0.startTime > 0.28 }
    if pulses.isEmpty {
      stopTimer()
    }
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let now = CACurrentMediaTime()
    for p in pulses {
      let progress = CGFloat(min(1.0, max(0.0, (now - p.startTime) / 0.28)))
      let radius = 10.0 + progress * 24.0
      let alpha = (1.0 - progress) * 0.85
      let ringRect = NSRect(x: p.center.x - radius, y: p.center.y - radius, width: radius * 2, height: radius * 2)
      let path = NSBezierPath(ovalIn: ringRect)
      NSColor(red: 0.96, green: 0.72, blue: 0.22, alpha: alpha).setStroke()
      path.lineWidth = 3.0 * (1.0 - progress * 0.4)
      path.stroke()
    }
  }
}

// MARK: - Real-time 48kHz Stereo AAC Audio Mixer (Mic + SCStream System Audio)

// Gene - Nov, 13, 2026: Serialize MacAudioMixer audioInput appends onto writerQueue, guard isStopped with NSLock, and defer start() until SCStream begins capturing.
// Old implementation:
// private final class MacAudioMixer: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
//   ...
//   private let audioInput: AVAssetWriterInput
//   private let elapsedMsProvider: () -> Int
//
//   init?(
//     audioInput: AVAssetWriterInput,
//     enableMic: Bool,
//     micDeviceId: String?,
//     elapsedMsProvider: @escaping () -> Int
//   ) {
//     guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true) else {
//       return nil
//     }
//     self.targetFormat = fmt
//     self.formatDesc = fmt.formatDescription
//     self.audioInput = audioInput
//     self.elapsedMsProvider = elapsedMsProvider
//     super.init()
//
//     if enableMic && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
//       setupMicSession(deviceId: micDeviceId)
//     }
//
//     let timerSrc = DispatchSource.makeTimerSource(queue: mixQueue)
//     timerSrc.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(2))
//     timerSrc.setEventHandler { [weak self] in
//       self?.drainMixChunk()
//     }
//     self.mixTimer = timerSrc
//     timerSrc.resume()
//   }
private final class MacAudioMixer: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
  private let targetFormat: AVAudioFormat
  private let formatDesc: CMAudioFormatDescription
  private let mixQueue = DispatchQueue(label: "com.snipsnap.audiomixer.mix", qos: .userInitiated)
  private let writerQueue: DispatchQueue
  private let lock = NSLock()

  private var sysBuffer: [Float] = []
  private var micBuffer: [Float] = []
  private var sysConverter: AVAudioConverter?
  private var sysSig: String = ""
  private var micConverter: AVAudioConverter?
  private var micSig: String = ""

  private var captureSession: AVCaptureSession?
  private var mixTimer: DispatchSourceTimer?
  private var isMicMuted: Bool = false
  private var isPaused: Bool = false
  private var isStopped: Bool = false
  private var isStarted: Bool = false
  private var nextAudioPts: CMTime = .zero
  private let chunkFrames = 960 // 20ms @ 48kHz

  private let audioInput: AVAssetWriterInput
  private let enableMic: Bool
  private let micDeviceId: String?
  private let elapsedMsProvider: () -> Int

  init?(
    audioInput: AVAssetWriterInput,
    writerQueue: DispatchQueue,
    enableMic: Bool,
    micDeviceId: String?,
    elapsedMsProvider: @escaping () -> Int
  ) {
    guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: true) else {
      return nil
    }
    self.targetFormat = fmt
    self.formatDesc = fmt.formatDescription
    self.audioInput = audioInput
    self.writerQueue = writerQueue
    self.enableMic = enableMic
    self.micDeviceId = micDeviceId
    self.elapsedMsProvider = elapsedMsProvider
    super.init()
  }

  private func checkStopped() -> Bool {
    lock.lock()
    let stopped = isStopped
    lock.unlock()
    return stopped
  }

  func start() {
    lock.lock()
    guard !isStopped, !isStarted else {
      lock.unlock()
      return
    }
    isStarted = true
    nextAudioPts = .zero
    lock.unlock()

    if enableMic && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
      setupMicSession(deviceId: micDeviceId)
    }

    let timerSrc = DispatchSource.makeTimerSource(queue: mixQueue)
    timerSrc.schedule(deadline: .now() + .milliseconds(20), repeating: .milliseconds(20), leeway: .milliseconds(2))
    timerSrc.setEventHandler { [weak self] in
      self?.drainMixChunk()
    }
    lock.lock()
    if !isStopped {
      self.mixTimer = timerSrc
      lock.unlock()
      timerSrc.resume()
    } else {
      lock.unlock()
      timerSrc.cancel()
    }
  }

  private func setupMicSession(deviceId: String?) {
    let session = AVCaptureSession()
    let dev: AVCaptureDevice?
    if let devId = deviceId, !devId.isEmpty {
      dev = AVCaptureDevice(uniqueID: devId) ?? AVCaptureDevice.default(for: .audio)
    } else {
      dev = AVCaptureDevice.default(for: .audio)
    }
    guard let audioDev = dev,
          let input = try? AVCaptureDeviceInput(device: audioDev),
          session.canAddInput(input)
    else { return }
    session.addInput(input)

    let output = AVCaptureAudioDataOutput()
    output.setSampleBufferDelegate(self, queue: mixQueue)
    guard session.canAddOutput(output) else { return }
    session.addOutput(output)
    self.captureSession = session
    mixQueue.async { [weak self] in
      self?.captureSession?.startRunning()
    }
  }

  func setMicrophoneMuted(_ muted: Bool) {
    lock.lock()
    isMicMuted = muted
    lock.unlock()
  }

  func setPaused(_ paused: Bool) {
    lock.lock()
    isPaused = paused
    if !paused {
      let curMs = max(0, elapsedMsProvider())
      let curTime = CMTime(value: Int64(curMs), timescale: 1000)
      if curTime > nextAudioPts {
        nextAudioPts = curTime
      }
      sysBuffer.removeAll(keepingCapacity: true)
      micBuffer.removeAll(keepingCapacity: true)
    }
    lock.unlock()
  }

  func appendSystemAudio(_ sampleBuffer: CMSampleBuffer) {
    // Gene - Nov, 13, 2026: Check stopped/paused state under lock.
    // Old implementation:
    // guard !isStopped, !isPaused else { return }
    lock.lock()
    let activeNow = !isStopped && !isPaused
    lock.unlock()
    guard activeNow else { return }
    let converted = convertToStereo48k(sampleBuffer, converter: &sysConverter, lastSig: &sysSig)
    guard !converted.isEmpty else { return }
    lock.lock()
    sysBuffer.append(contentsOf: converted)
    let maxCap = 48_000 * 2
    if sysBuffer.count > maxCap {
      sysBuffer.removeFirst(sysBuffer.count - maxCap)
    }
    lock.unlock()
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    // Gene - Nov, 13, 2026: Check stopped/paused/muted state under lock.
    // Old implementation:
    // guard !isStopped, !isPaused else { return }
    // lock.lock()
    // let mutedNow = isMicMuted
    // lock.unlock()
    // guard !mutedNow else { return }
    lock.lock()
    let activeNow = !isStopped && !isPaused && !isMicMuted
    lock.unlock()
    guard activeNow else { return }
    let converted = convertToStereo48k(sampleBuffer, converter: &micConverter, lastSig: &micSig)
    guard !converted.isEmpty else { return }
    lock.lock()
    micBuffer.append(contentsOf: converted)
    let maxCap = 48_000 * 2
    if micBuffer.count > maxCap {
      micBuffer.removeFirst(micBuffer.count - maxCap)
    }
    lock.unlock()
  }

  private func convertToStereo48k(
    _ sbuf: CMSampleBuffer,
    converter: inout AVAudioConverter?,
    lastSig: inout String
  ) -> [Float] {
    guard let fmtDesc = CMSampleBufferGetFormatDescription(sbuf) else { return [] }
    let nFrames = CMSampleBufferGetNumSamples(sbuf)
    guard nFrames > 0 else { return [] }
    let srcFmt = AVAudioFormat(cmAudioFormatDescription: fmtDesc)
    let asbd = srcFmt.streamDescription.pointee
    let sig = "\(asbd.mSampleRate)_\(asbd.mChannelsPerFrame)_\(asbd.mFormatFlags)_\(asbd.mBitsPerChannel)"
    if converter == nil || lastSig != sig {
      converter = AVAudioConverter(from: srcFmt, to: targetFormat)
      lastSig = sig
    }
    guard let conv = converter else { return [] }

    var retainedBlk: CMBlockBuffer?
    var ablBytesNeeded = 0
    CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
      sbuf,
      bufferListSizeNeededOut: &ablBytesNeeded,
      bufferListOut: nil,
      bufferListSize: 0,
      blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil,
      flags: 0,
      blockBufferOut: &retainedBlk
    )
    guard ablBytesNeeded > 0 else { return [] }
    let rawMem = UnsafeMutableRawPointer.allocate(byteCount: ablBytesNeeded, alignment: MemoryLayout<AudioBufferList>.alignment)
    defer { rawMem.deallocate() }
    let ablPtr = rawMem.bindMemory(to: AudioBufferList.self, capacity: 1)
    let ablStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
      sbuf,
      bufferListSizeNeededOut: nil,
      bufferListOut: ablPtr,
      bufferListSize: ablBytesNeeded,
      blockBufferAllocator: nil,
      blockBufferMemoryAllocator: nil,
      flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
      blockBufferOut: &retainedBlk
    )
    guard ablStatus == noErr,
          let srcPCM = AVAudioPCMBuffer(pcmFormat: srcFmt, bufferListNoCopy: ablPtr, deallocator: nil)
    else { return [] }

    let outCap = AVAudioFrameCount(max(128, Int(Double(nFrames) * (48_000.0 / max(8000.0, srcFmt.sampleRate))) + 32))
    guard let dstPCM = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCap) else { return [] }

    var provided = false
    var convErr: NSError?
    let convStatus = conv.convert(to: dstPCM, error: &convErr) { _, inStatus in
      if provided {
        inStatus.pointee = .noDataNow
        return nil
      }
      provided = true
      inStatus.pointee = .haveData
      return srcPCM
    }
    guard convStatus != .error,
          dstPCM.frameLength > 0,
          let fPtr = dstPCM.audioBufferList.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self)
    else { return [] }

    return Array(UnsafeBufferPointer(start: fPtr, count: Int(dstPCM.frameLength) * 2))
  }

  // Gene - Nov, 13, 2026: Lock isStopped/isPaused and serialize audioInput.append onto writerQueue so it can never race with AVAssetWriter.finishWriting().
  // Old implementation:
  // private func drainMixChunk() {
  //   guard !isStopped else { return }
  //   let needed = chunkFrames * 2
  //
  //   lock.lock()
  //   if isPaused {
  //     lock.unlock()
  //     return
  //   }
  //   ...
  //   guard audioInput.isReadyForMoreMediaData else { return }
  //   ...
  //   if sbStatus == noErr, let outSB = sbOut {
  //     audioInput.append(outSB)
  //   }
  // }
  //
  // func stop() {
  //   isStopped = true
  //   mixTimer?.cancel()
  //   mixTimer = nil
  //   let capSess = captureSession
  //   captureSession = nil
  //   mixQueue.async {
  //     if let s = capSess, s.isRunning {
  //       s.stopRunning()
  //     }
  //   }
  // }
  private func drainMixChunk() {
    let needed = chunkFrames * 2

    lock.lock()
    if isStopped || isPaused {
      lock.unlock()
      return
    }
    var mixed = [Float](repeating: 0.0, count: needed)
    let sysTake = min(needed, sysBuffer.count)
    if sysTake > 0 {
      for i in 0..<sysTake {
        mixed[i] += sysBuffer[i]
      }
      sysBuffer.removeFirst(sysTake)
    }
    let micTake = min(needed, micBuffer.count)
    if micTake > 0 {
      if !isMicMuted {
        for i in 0..<micTake {
          mixed[i] += micBuffer[i]
        }
      }
      micBuffer.removeFirst(micTake)
    }
    for i in 0..<needed {
      mixed[i] = tanhf(mixed[i])
    }
    let pts = nextAudioPts
    nextAudioPts = CMTimeAdd(pts, CMTime(value: CMTimeValue(chunkFrames), timescale: 48_000))
    lock.unlock()

    let byteLen = needed * MemoryLayout<Float>.size
    var blockOut: CMBlockBuffer?
    let blkStatus = CMBlockBufferCreateWithMemoryBlock(
      allocator: kCFAllocatorDefault,
      memoryBlock: nil,
      blockLength: byteLen,
      blockAllocator: kCFAllocatorDefault,
      customBlockSource: nil,
      offsetToData: 0,
      dataLength: byteLen,
      flags: kCMBlockBufferAssureMemoryNowFlag,
      blockBufferOut: &blockOut
    )
    guard blkStatus == noErr, let blk = blockOut else { return }

    let copyStatus = mixed.withUnsafeBytes { rawBytes -> OSStatus in
      guard let basePtr = rawBytes.baseAddress else { return -1 }
      return CMBlockBufferReplaceDataBytes(with: basePtr, blockBuffer: blk, offsetIntoDestination: 0, dataLength: byteLen)
    }
    guard copyStatus == noErr else { return }

    var sbOut: CMSampleBuffer?
    let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
      allocator: kCFAllocatorDefault,
      dataBuffer: blk,
      formatDescription: formatDesc,
      sampleCount: chunkFrames,
      presentationTimeStamp: pts,
      packetDescriptions: nil,
      sampleBufferOut: &sbOut
    )
    if sbStatus == noErr, let outSB = sbOut {
      let sbBox = UncheckedSendableBox(value: outSB)
      writerQueue.async { [weak self] in
        guard let strongSelf = self,
              !strongSelf.checkStopped(),
              strongSelf.audioInput.isReadyForMoreMediaData
        else { return }
        _ = strongSelf.audioInput.append(sbBox.value)
      }
    }
  }

  func stop() {
    lock.lock()
    isStopped = true
    let timerToCancel = mixTimer
    mixTimer = nil
    let capSess = captureSession
    captureSession = nil
    lock.unlock()

    timerToCancel?.cancel()
    mixQueue.async {
      if let s = capSess, s.isRunning {
        s.stopRunning()
      }
    }
  }
}

// MARK: - ScreenCaptureKit 60fps Recorder Session

// Gene - Nov, 13, 2026: Conform MacScreenRecordingSession to @unchecked Sendable and add NSLock-guarded stop state helpers for safe multi-queue teardown.
// Old implementation:
// private final class MacScreenRecordingSession: NSObject, SCStreamOutput, SCStreamDelegate {
private final class MacScreenRecordingSession: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  private let stateLock = NSLock()
  private var didBeginWriterFinalize: Bool = false
  let targetPath: String
  let thumbnailPath: String
  let displayID: CGDirectDisplayID
  let screenQuartzFrame: CGRect
  let pointRect: CGRect
  let scale: CGFloat
  let fps: Int
  let recordAudio: Bool
  let microphoneDeviceId: String?
  let recordSystemAudio: Bool
  let recordCursor: Bool
  // Gene - Dec, 26, 2026: store opt-in keystroke capture flag and event capture state
  let recordKeystrokes: Bool
  let onTick: (Int, Bool) -> Void
  let onStreamError: (String) -> Void

  private let eventLock = NSLock()
  private var monitorsStopped: Bool = false
  private var recordedClickEvents: [[String: Any]] = []
  private var recordedKeystrokeEvents: [[String: Any]] = []
  private var clickGlobalMonitor: Any?
  private var clickLocalMonitor: Any?
  private var keyGlobalMonitor: Any?
  private var keyLocalMonitor: Any?
  private var lastClickEventNumber: Int = 0
  private var lastKeystrokeLabel: String = ""
  private var lastKeystrokeMonotonicNs: UInt64 = 0
  private let maxRecordedEvents = 5000

  private let writerQueue = DispatchQueue(label: "com.snipsnap.screcorder.writer", qos: .userInteractive)
  private let audioSampleQueue = DispatchQueue(label: "com.snipsnap.screcorder.audio", qos: .userInitiated)
  private var assetWriter: AVAssetWriter?
  private var videoInput: AVAssetWriterInput?
  private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
  private var audioInput: AVAssetWriterInput?
  private var scStream: SCStream?
  private var audioMixer: MacAudioMixer?
  private var tickTimer: DispatchSourceTimer?

  // Gene - Dec, 02, 2026: Synchronize isPaused across writerQueue, audioSampleQueue, and main via stateLock.
  // Old implementation:
  // private(set) var isPaused: Bool = false
  private var _isPaused: Bool = false
  var isPaused: Bool {
    get {
      stateLock.lock()
      let val = _isPaused
      stateLock.unlock()
      return val
    }
    set {
      stateLock.lock()
      _isPaused = newValue
      stateLock.unlock()
    }
  }
  private(set) var isMicrophoneMuted: Bool = false
  private var isStopped: Bool = false
  private var startTimestampNs: UInt64 = 0
  private var pauseStartNs: UInt64 = 0
  private var totalPausedNs: UInt64 = 0
  private var frameCount: Int64 = 0
  private var lastVideoPts: CMTime = CMTime(value: -1, timescale: 1000)
  private var lastFrameWallNs: UInt64 = 0
  private var lastPixelBuffer: CVPixelBuffer?
  private var wroteThumbnail: Bool = false
  private(set) var pixelWidth: Int = 0
  private(set) var pixelHeight: Int = 0

  // Gene - Dec, 26, 2026: accept recordKeystrokes and synchronize timing fields for main-thread event capture
  // init(
  //   targetPath: String,
  //   thumbnailPath: String,
  //   displayID: CGDirectDisplayID,
  //   screenQuartzFrame: CGRect,
  //   pointRect: CGRect,
  //   scale: CGFloat,
  //   fps: Int,
  //   recordAudio: Bool,
  //   microphoneDeviceId: String?,
  //   recordSystemAudio: Bool,
  //   recordCursor: Bool,
  //   onTick: @escaping (Int, Bool) -> Void,
  //   onStreamError: @escaping (String) -> Void
  // ) {
  init(
    targetPath: String,
    thumbnailPath: String,
    displayID: CGDirectDisplayID,
    screenQuartzFrame: CGRect,
    pointRect: CGRect,
    scale: CGFloat,
    fps: Int,
    recordAudio: Bool,
    microphoneDeviceId: String?,
    recordSystemAudio: Bool,
    recordCursor: Bool,
    recordKeystrokes: Bool,
    onTick: @escaping (Int, Bool) -> Void,
    onStreamError: @escaping (String) -> Void
  ) {
    self.targetPath = targetPath
    self.thumbnailPath = thumbnailPath
    self.displayID = displayID
    self.screenQuartzFrame = screenQuartzFrame
    self.pointRect = pointRect
    self.scale = scale
    self.fps = fps
    self.recordAudio = recordAudio
    self.microphoneDeviceId = microphoneDeviceId
    self.recordSystemAudio = recordSystemAudio
    self.recordCursor = recordCursor
    self.recordKeystrokes = recordKeystrokes
    self.onTick = onTick
    self.onStreamError = onStreamError
    super.init()

    let rawW = max(64, Int((pointRect.width * scale).rounded()))
    let rawH = max(64, Int((pointRect.height * scale).rounded()))
    self.pixelWidth = rawW & ~1
    self.pixelHeight = rawH & ~1
  }

  deinit {
    removeInputMonitors()
  }

  func checkStopped() -> Bool {
    stateLock.lock()
    let stopped = isStopped
    stateLock.unlock()
    return stopped
  }

  private func markStoppedIfNeeded() -> Bool {
    stateLock.lock()
    if isStopped {
      stateLock.unlock()
      return false
    }
    isStopped = true
    stateLock.unlock()
    return true
  }

  func setMicrophoneMuted(_ muted: Bool) {
    isMicrophoneMuted = muted
    audioMixer?.setMicrophoneMuted(muted)
  }

  // Gene - Dec, 26, 2026: lock timing reads so main-thread event monitors read pause-adjusted elapsed ms safely
  // func currentElapsedMs() -> Int {
  //   guard startTimestampNs > 0 else { return 0 }
  //   let now = DispatchTime.now().uptimeNanoseconds
  //   let effectiveNow = isPaused ? pauseStartNs : now
  //   guard effectiveNow > startTimestampNs + totalPausedNs else { return 0 }
  //   return Int((effectiveNow - startTimestampNs - totalPausedNs) / 1_000_000)
  // }
  func currentElapsedMs() -> Int {
    stateLock.lock()
    let startNs = startTimestampNs
    let paused = _isPaused
    let pStartNs = pauseStartNs
    let totPausedNs = totalPausedNs
    stateLock.unlock()
    guard startNs > 0 else { return 0 }
    let now = DispatchTime.now().uptimeNanoseconds
    let effectiveNow = paused ? pStartNs : now
    guard effectiveNow > startNs + totPausedNs else { return 0 }
    return Int((effectiveNow - startNs - totPausedNs) / 1_000_000)
  }

  // Gene - Dec, 26, 2026: hold stateLock across pause/resume timing updates so event monitors never race
  func pause() {
    writerQueue.async { [weak self] in
      // guard let strongSelf = self, !strongSelf.isPaused, !strongSelf.isStopped else { return }
      // strongSelf.isPaused = true
      // strongSelf.pauseStartNs = DispatchTime.now().uptimeNanoseconds
      guard let strongSelf = self else { return }
      strongSelf.stateLock.lock()
      if strongSelf._isPaused || strongSelf.isStopped {
        strongSelf.stateLock.unlock()
        return
      }
      strongSelf._isPaused = true
      strongSelf.pauseStartNs = DispatchTime.now().uptimeNanoseconds
      strongSelf.stateLock.unlock()
      strongSelf.audioMixer?.setPaused(true)
      strongSelf.onTick(strongSelf.currentElapsedMs(), true)
    }
  }

  func resume() {
    writerQueue.async { [weak self] in
      // guard let strongSelf = self, strongSelf.isPaused, !strongSelf.isStopped else { return }
      // let now = DispatchTime.now().uptimeNanoseconds
      // if now > strongSelf.pauseStartNs {
      //   strongSelf.totalPausedNs += (now - strongSelf.pauseStartNs)
      // }
      // strongSelf.isPaused = false
      guard let strongSelf = self else { return }
      strongSelf.stateLock.lock()
      if !strongSelf._isPaused || strongSelf.isStopped {
        strongSelf.stateLock.unlock()
        return
      }
      let now = DispatchTime.now().uptimeNanoseconds
      if now > strongSelf.pauseStartNs {
        strongSelf.totalPausedNs += (now - strongSelf.pauseStartNs)
      }
      strongSelf._isPaused = false
      strongSelf.stateLock.unlock()
      strongSelf.audioMixer?.setPaused(false)
      strongSelf.onTick(strongSelf.currentElapsedMs(), false)
    }
  }

  func prepareAndStart(excludingWindowNumbers: [Int], completion: @escaping (Bool) -> Void) {
    eventLock.lock()
    monitorsStopped = false
    eventLock.unlock()
    // Gene - Nov, 13, 2026: Use SCShareableContent.getExcludingDesktopWindows completion-handler API on macOS 13+.
    // SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, shareErr in
    SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, shareErr in
      guard let strongSelf = self else {
        completion(false)
        return
      }
      guard shareErr == nil, let scContent = content else {
        completion(false)
        return
      }
      guard let matchedDisplay = scContent.displays.first(where: { $0.displayID == strongSelf.displayID })
        ?? scContent.displays.first
      else {
        completion(false)
        return
      }

      let excludedSet = Set(excludingWindowNumbers)
      let excludedWindows = scContent.windows.filter { excludedSet.contains(Int($0.windowID)) }
      let filter = SCContentFilter(display: matchedDisplay, excludingWindows: excludedWindows)

      let config = SCStreamConfiguration()
      config.width = strongSelf.pixelWidth
      config.height = strongSelf.pixelHeight
      config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(15, strongSelf.fps)))
      config.pixelFormat = kCVPixelFormatType_32BGRA
      config.showsCursor = strongSelf.recordCursor
      config.capturesAudio = strongSelf.recordSystemAudio
      config.sampleRate = 48_000
      config.channelCount = 2
      config.excludesCurrentProcessAudio = true
      config.queueDepth = 5

      let localX = max(0, strongSelf.pointRect.origin.x - strongSelf.screenQuartzFrame.origin.x)
      let localY = max(0, strongSelf.pointRect.origin.y - strongSelf.screenQuartzFrame.origin.y)
      let cropW = min(strongSelf.screenQuartzFrame.width - localX, strongSelf.pointRect.width)
      let cropH = min(strongSelf.screenQuartzFrame.height - localY, strongSelf.pointRect.height)
      if cropW >= 8 && cropH >= 8 &&
        (abs(cropW - strongSelf.screenQuartzFrame.width) > 2 ||
         abs(cropH - strongSelf.screenQuartzFrame.height) > 2 ||
         localX > 1 || localY > 1)
      {
        config.sourceRect = CGRect(x: localX, y: localY, width: cropW, height: cropH)
      }

      strongSelf.writerQueue.async {
        guard strongSelf.setupWriter() else {
          completion(false)
          return
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: strongSelf)
        do {
          try stream.addStreamOutput(strongSelf, type: .screen, sampleHandlerQueue: strongSelf.writerQueue)
          if strongSelf.recordSystemAudio {
            try stream.addStreamOutput(strongSelf, type: .audio, sampleHandlerQueue: strongSelf.audioSampleQueue)
          }
        } catch {
          strongSelf.assetWriter?.cancelWriting()
          completion(false)
          return
        }

        stream.startCapture { startErr in
          if startErr != nil {
            strongSelf.writerQueue.async {
              strongSelf.audioMixer?.stop()
              strongSelf.assetWriter?.cancelWriting()
            }
            completion(false)
            return
          }
          strongSelf.writerQueue.async {
            strongSelf.scStream = stream
            // Gene - Dec, 26, 2026: guard startTimestampNs under stateLock before starting input monitors
            // strongSelf.startTimestampNs = DispatchTime.now().uptimeNanoseconds
            // strongSelf.lastFrameWallNs = strongSelf.startTimestampNs
            strongSelf.stateLock.lock()
            strongSelf.startTimestampNs = DispatchTime.now().uptimeNanoseconds
            strongSelf.lastFrameWallNs = strongSelf.startTimestampNs
            strongSelf.stateLock.unlock()
            // Gene - Dec, 26, 2026: start recording click and opt-in keystroke monitors once stream capture is active
            strongSelf.installInputMonitors()
            // Gene - Nov, 13, 2026: Start audio mixer timer & mic session after SCStream begins capturing frames so audio/video timestamps align.
            strongSelf.audioMixer?.start()
            strongSelf.startKeepAliveTimer()
            completion(true)
          }
        }
      }
    }
  }

  private func setupWriter() -> Bool {
    let url = URL(fileURLWithPath: targetPath)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: url)

    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
      return false
    }

    let bitrate = max(3_000_000, pixelWidth * pixelHeight * (fps >= 50 ? 6 : 4))
    let compressionProps: [String: Any] = [
      AVVideoAverageBitRateKey: bitrate,
      AVVideoMaxKeyFrameIntervalKey: fps * 2,
      AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
    ]
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: pixelWidth,
      AVVideoHeightKey: pixelHeight,
      AVVideoCompressionPropertiesKey: compressionProps
    ]
    let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    vInput.expectsMediaDataInRealTime = true

    let bufAttrs: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: pixelWidth,
      kCVPixelBufferHeightKey as String: pixelHeight
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: vInput,
      sourcePixelBufferAttributes: bufAttrs
    )
    guard writer.canAdd(vInput) else { return false }
    writer.add(vInput)

    var aInput: AVAssetWriterInput?
    if recordAudio || recordSystemAudio {
      let audioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVNumberOfChannelsKey: 2,
        AVSampleRateKey: 48_000,
        AVEncoderBitRateKey: 192_000
      ]
      let candidateAudio = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
      candidateAudio.expectsMediaDataInRealTime = true
      if writer.canAdd(candidateAudio) {
        writer.add(candidateAudio)
        aInput = candidateAudio
      }
    }

    guard writer.startWriting() else { return false }
    writer.startSession(atSourceTime: .zero)

    self.assetWriter = writer
    self.videoInput = vInput
    self.pixelBufferAdaptor = adaptor
    self.audioInput = aInput
    if let addedAudio = aInput {
      // Gene - Nov, 13, 2026: Pass writerQueue to MacAudioMixer so audio sample appends are serialized on the AVAssetWriter queue.
      // Old implementation:
      // self.audioMixer = MacAudioMixer(
      //   audioInput: addedAudio,
      //   enableMic: recordAudio,
      //   micDeviceId: microphoneDeviceId,
      //   elapsedMsProvider: { [weak self] in self?.currentElapsedMs() ?? 0 }
      // )
      self.audioMixer = MacAudioMixer(
        audioInput: addedAudio,
        writerQueue: writerQueue,
        enableMic: recordAudio,
        micDeviceId: microphoneDeviceId,
        elapsedMsProvider: { [weak self] in self?.currentElapsedMs() ?? 0 }
      )
      self.audioMixer?.setMicrophoneMuted(isMicrophoneMuted)
    }
    return true
  }

  private func startKeepAliveTimer() {
    let t = DispatchSource.makeTimerSource(queue: writerQueue)
    t.schedule(deadline: .now() + .milliseconds(200), repeating: .milliseconds(200), leeway: .milliseconds(10))
    t.setEventHandler { [weak self] in
      self?.onKeepAliveTick()
    }
    self.tickTimer = t
    t.resume()
  }

  private func onKeepAliveTick() {
    // Gene - Nov, 13, 2026: Check stopped flag under NSLock.
    // Old implementation:
    // guard !isStopped else { return }
    guard !checkStopped() else { return }
    let elapsed = currentElapsedMs()
    onTick(elapsed, isPaused)
    if isPaused { return }

    let nowNs = DispatchTime.now().uptimeNanoseconds
    if nowNs - lastFrameWallNs >= 300_000_000, let cached = lastPixelBuffer {
      appendPixelBuffer(cached, atMs: elapsed)
    }
  }

  func stream(
    _ stream: SCStream,
    didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
    of type: SCStreamOutputType
  ) {
    // Gene - Nov, 13, 2026: Check stopped flag under NSLock across writerQueue and audioSampleQueue.
    // Old implementation:
    // guard !isStopped else { return }
    guard !checkStopped() else { return }
    switch type {
    case .audio:
      if !isPaused {
        audioMixer?.appendSystemAudio(sampleBuffer)
      }
    case .screen:
      guard CMSampleBufferDataIsReady(sampleBuffer) else { return }
      if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
         let rawStatus = attachments.first?[.status] as? Int,
         let fStatus = SCFrameStatus(rawValue: rawStatus),
         fStatus != .complete
      {
        return
      }
      guard !isPaused, let pixBuf = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
      let elapsed = currentElapsedMs()
      lastFrameWallNs = DispatchTime.now().uptimeNanoseconds
      lastPixelBuffer = pixBuf

      if !wroteThumbnail && !thumbnailPath.isEmpty {
        wroteThumbnail = true
        saveThumbnailPixelBuffer(pixBuf, toPath: thumbnailPath)
      }
      appendPixelBuffer(pixBuf, atMs: elapsed)
    // Gene - Nov, 13, 2026: Use default branch so newer SCStreamOutputType cases (e.g., .microphone) are handled exhaustively without compiler warning.
    // Old implementation:
    // @unknown default:
    //   break
    default:
      break
    }
  }

  func stream(_ stream: SCStream, didStopWithError error: Error) {
    // Gene - Nov, 13, 2026: Check stopped flag under NSLock before forwarding stream errors.
    // Old implementation:
    // guard !isStopped else { return }
    guard !checkStopped() else { return }
    onStreamError(error.localizedDescription)
  }

  private func appendPixelBuffer(_ pixBuf: CVPixelBuffer, atMs ms: Int) {
    guard let vInput = videoInput,
          let adaptor = pixelBufferAdaptor,
          vInput.isReadyForMoreMediaData
    else { return }

    var pts = CMTime(value: Int64(max(0, ms)), timescale: 1000)
    if pts <= lastVideoPts {
      pts = CMTimeAdd(lastVideoPts, CMTime(value: 1, timescale: 1000))
    }
    if adaptor.append(pixBuf, withPresentationTime: pts) {
      lastVideoPts = pts
      frameCount += 1
    }
  }

  private func synthesizeFallbackPixelBuffer() -> CVPixelBuffer? {
    guard let pool = pixelBufferAdaptor?.pixelBufferPool else { return nil }
    var outBuf: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBuf) == kCVReturnSuccess,
          let buf = outBuf
    else { return nil }
    CVPixelBufferLockBaseAddress(buf, [])
    if let base = CVPixelBufferGetBaseAddress(buf) {
      let bytesTotal = CVPixelBufferGetBytesPerRow(buf) * pixelHeight
      memset(base, 0, bytesTotal)
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    return buf
  }

  private func saveThumbnailPixelBuffer(_ pixBuf: CVPixelBuffer, toPath path: String) {
    let ciImg = CIImage(cvPixelBuffer: pixBuf)
    let ctx = CIContext(options: nil)
    guard let cgImg = ctx.createCGImage(ciImg, from: CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pixBuf), height: CVPixelBufferGetHeight(pixBuf))) else {
      return
    }
    let thumbURL = URL(fileURLWithPath: path)
    try? FileManager.default.createDirectory(at: thumbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    let rep = NSBitmapImageRep(cgImage: cgImg)
    if let pngData = rep.representation(using: .png, properties: [:]) {
      try? pngData.write(to: thumbURL, options: .atomic)
    }
  }

  // Gene - Nov, 13, 2026: Strongly retain self through stopCapture and AVAssetWriter.finishWriting(), await SCStream.stopCapture (300ms cap), log/clean failed writes, and verify output file before returning metadata.
  // Old implementation:
  // func stop(cancel: Bool, completion: @escaping ([String: Any]?) -> Void) {
  //   writerQueue.async { [weak self] in
  //     guard let strongSelf = self else {
  //       completion(nil)
  //       return
  //     }
  //     if strongSelf.isStopped {
  //       completion(nil)
  //       return
  //     }
  //     strongSelf.isStopped = true
  //     let finalDurationMs = max(120, strongSelf.currentElapsedMs())
  //
  //     strongSelf.tickTimer?.cancel()
  //     strongSelf.tickTimer = nil
  //     strongSelf.audioMixer?.stop()
  //     strongSelf.audioMixer = nil
  //
  //     let activeStream = strongSelf.scStream
  //     strongSelf.scStream = nil
  //     activeStream?.stopCapture { _ in }
  //
  //     guard let writer = strongSelf.assetWriter, let vInput = strongSelf.videoInput else {
  //       completion(nil)
  //       return
  //     }
  //
  //     if cancel {
  //       writer.cancelWriting()
  //       try? FileManager.default.removeItem(atPath: strongSelf.targetPath)
  //       if !strongSelf.thumbnailPath.isEmpty {
  //         try? FileManager.default.removeItem(atPath: strongSelf.thumbnailPath)
  //       }
  //       completion(nil)
  //       return
  //     }
  //
  //     // Guarantee static-screen & ultra-short clips always have >=2 valid frames.
  //     if strongSelf.frameCount == 0 {
  //       if let fallback = strongSelf.synthesizeFallbackPixelBuffer() {
  //         strongSelf.appendPixelBuffer(fallback, atMs: 0)
  //         strongSelf.appendPixelBuffer(fallback, atMs: finalDurationMs)
  //       }
  //     } else if let cached = strongSelf.lastPixelBuffer {
  //       strongSelf.appendPixelBuffer(cached, atMs: finalDurationMs)
  //     }
  //
  //     vInput.markAsFinished()
  //     strongSelf.audioInput?.markAsFinished()
  //     writer.finishWriting {
  //       let ok = writer.status == .completed
  //       if !ok {
  //         completion(nil)
  //         return
  //       }
  //       let info: [String: Any] = [
  //         "filePath": strongSelf.targetPath,
  //         "thumbnailPath": strongSelf.thumbnailPath,
  //         "durationMs": finalDurationMs,
  //         "width": strongSelf.pixelWidth,
  //         "height": strongSelf.pixelHeight,
  //         "hasAudio": (strongSelf.recordAudio || strongSelf.recordSystemAudio)
  //       ]
  //       completion(info)
  //     }
  //   }
  // }
  func stop(cancel: Bool, completion: @escaping ([String: Any]?) -> Void) {
    // Gene - Dec, 26, 2026: tear down click and keystroke monitors immediately when recording stops
    removeInputMonitors()
    let completionBox = UncheckedSendableBox(value: completion)
    writerQueue.async { [self] in
      guard self.markStoppedIfNeeded() else {
        completionBox.value(nil)
        return
      }
      let finalDurationMs = max(120, self.currentElapsedMs())

      self.tickTimer?.cancel()
      self.tickTimer = nil
      self.audioMixer?.stop()
      self.audioMixer = nil

      let activeStream = self.scStream
      self.scStream = nil

      let finalizeWriter: @Sendable () -> Void = { [self] in
        guard let writer = self.assetWriter, let vInput = self.videoInput else {
          self.lastPixelBuffer = nil
          completionBox.value(nil)
          return
        }

        if cancel {
          writer.cancelWriting()
          self.assetWriter = nil
          self.videoInput = nil
          self.pixelBufferAdaptor = nil
          self.audioInput = nil
          self.lastPixelBuffer = nil
          try? FileManager.default.removeItem(atPath: self.targetPath)
          if !self.thumbnailPath.isEmpty {
            try? FileManager.default.removeItem(atPath: self.thumbnailPath)
          }
          completionBox.value(nil)
          return
        }

        // Guarantee static-screen & ultra-short clips always have >=2 valid frames.
        if self.frameCount == 0 {
          if let fallback = self.synthesizeFallbackPixelBuffer() {
            self.appendPixelBuffer(fallback, atMs: 0)
            self.appendPixelBuffer(fallback, atMs: finalDurationMs)
          }
        } else if let cached = self.lastPixelBuffer {
          self.appendPixelBuffer(cached, atMs: finalDurationMs)
        }
        self.lastPixelBuffer = nil

        vInput.markAsFinished()
        self.audioInput?.markAsFinished()
        // Gene - Nov, 13, 2026: Wrap non-Sendable AVAssetWriter in UncheckedSendableBox inside finishWriting completion to eliminate Swift 6 Sendable warning.
        // Old implementation:
        // writer.finishWriting { [self] in
        //   let ok = writer.status == .completed
        //   if !ok {
        //     NSLog("SnipSnap AVAssetWriter finishWriting failed: status=%ld error=%@", writer.status.rawValue, writer.error?.localizedDescription ?? "unknown")
        //   }
        let writerBox = UncheckedSendableBox(value: writer)
        writer.finishWriting { [self] in
          let finishedWriter = writerBox.value
          let ok = finishedWriter.status == .completed
          if !ok {
            NSLog("SnipSnap AVAssetWriter finishWriting failed: status=%ld error=%@", finishedWriter.status.rawValue, finishedWriter.error?.localizedDescription ?? "unknown")
          }
          self.assetWriter = nil
          self.videoInput = nil
          self.pixelBufferAdaptor = nil
          self.audioInput = nil

          let attrs = try? FileManager.default.attributesOfItem(atPath: self.targetPath)
          let fileSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0
          if !ok || fileSize <= 0 {
            try? FileManager.default.removeItem(atPath: self.targetPath)
            if !self.thumbnailPath.isEmpty {
              try? FileManager.default.removeItem(atPath: self.thumbnailPath)
            }
            completionBox.value(nil)
            return
          }
          // Gene - Dec, 26, 2026: attach recorded clickEvents and opt-in keystrokeEvents to recording result payload
          // let info: [String: Any] = [
          //   "filePath": self.targetPath,
          //   "thumbnailPath": self.thumbnailPath,
          //   "durationMs": finalDurationMs,
          //   "width": self.pixelWidth,
          //   "height": self.pixelHeight,
          //   "hasAudio": (self.recordAudio || self.recordSystemAudio)
          // ]
          let (clicks, keystrokes) = self.snapshotRecordedEvents()
          let info: [String: Any] = [
            "filePath": self.targetPath,
            "thumbnailPath": self.thumbnailPath,
            "durationMs": finalDurationMs,
            "width": self.pixelWidth,
            "height": self.pixelHeight,
            "hasAudio": (self.recordAudio || self.recordSystemAudio),
            "clickEvents": clicks,
            "keystrokeEvents": keystrokes
          ]
          completionBox.value(info)
        }
      }

      let resumeFinalize: @Sendable () -> Void = { [self] in
        self.writerQueue.async { [self] in
          guard !self.didBeginWriterFinalize else { return }
          self.didBeginWriterFinalize = true
          finalizeWriter()
        }
      }

      if let streamToStop = activeStream {
        self.writerQueue.asyncAfter(deadline: .now() + .milliseconds(300)) {
          resumeFinalize()
        }
        streamToStop.stopCapture { _ in
          resumeFinalize()
        }
      } else {
        self.didBeginWriterFinalize = true
        finalizeWriter()
      }
    }
  }

  // Gene - Dec, 26, 2026: capture normalized clicks and IsSecureEventInputEnabled-guarded modifier/special keystrokes
  private func installInputMonitors() {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, !self.checkStopped() else { return }
      self.eventLock.lock()
      if self.monitorsStopped {
        self.eventLock.unlock()
        return
      }
      let needsClickMonitors = (self.clickGlobalMonitor == nil && self.clickLocalMonitor == nil)
      let needsKeyMonitors = self.recordKeystrokes && (self.keyGlobalMonitor == nil && self.keyLocalMonitor == nil)
      self.eventLock.unlock()

      var installedClickG: Any?
      var installedClickL: Any?
      var installedKeyG: Any?
      var installedKeyL: Any?

      if needsClickMonitors {
        installedClickG = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
          self?.handleRecordedClick(event: event, isLocal: false)
        }
        installedClickL = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
          self?.handleRecordedClick(event: event, isLocal: true)
          return event
        }
      }

      if needsKeyMonitors {
        installedKeyG = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
          self?.handleRecordedKeyDown(event: event)
        }
        installedKeyL = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
          self?.handleRecordedKeyDown(event: event)
          return event
        }
      }

      self.eventLock.lock()
      if self.monitorsStopped || self.checkStopped() {
        self.eventLock.unlock()
        for monitor in [installedClickG, installedClickL, installedKeyG, installedKeyL].compactMap({ $0 }) {
          NSEvent.removeMonitor(monitor)
        }
        return
      }
      if self.clickGlobalMonitor == nil { self.clickGlobalMonitor = installedClickG }
      if self.clickLocalMonitor == nil { self.clickLocalMonitor = installedClickL }
      if self.keyGlobalMonitor == nil { self.keyGlobalMonitor = installedKeyG }
      if self.keyLocalMonitor == nil { self.keyLocalMonitor = installedKeyL }
      self.eventLock.unlock()
    }
  }

  private func removeInputMonitors() {
    eventLock.lock()
    monitorsStopped = true
    let cg = clickGlobalMonitor
    let cl = clickLocalMonitor
    let kg = keyGlobalMonitor
    let kl = keyLocalMonitor
    clickGlobalMonitor = nil
    clickLocalMonitor = nil
    keyGlobalMonitor = nil
    keyLocalMonitor = nil
    eventLock.unlock()

    let monitors = [cg, cl, kg, kl].compactMap { $0 }
    if monitors.isEmpty { return }
    let box = UncheckedSendableBox(value: monitors)
    if Thread.isMainThread {
      for monitor in box.value {
        NSEvent.removeMonitor(monitor)
      }
    } else {
      DispatchQueue.main.async {
        for monitor in box.value {
          NSEvent.removeMonitor(monitor)
        }
      }
    }
  }

  private func snapshotRecordedEvents() -> ([[String: Any]], [[String: Any]]) {
    eventLock.lock()
    let clicks = recordedClickEvents
    let keystrokes = recordedKeystrokeEvents
    eventLock.unlock()
    return (clicks, keystrokes)
  }

  private func handleRecordedClick(event: NSEvent, isLocal: Bool) {
    guard !checkStopped() else { return }
    stateLock.lock()
    let started = startTimestampNs > 0
    let paused = _isPaused
    stateLock.unlock()
    guard started, !paused else { return }

    // Skip clicks on non-captured SnipSnap HUD/overlay windows (sharingType == .none).
    if isLocal, let win = event.window, win.sharingType == .none {
      return
    }
    guard pointRect.width > 0, pointRect.height > 0 else { return }

    let primaryHeight = NSScreen.screens.first?.frame.height ?? screenQuartzFrame.height
    let mouseLoc = NSEvent.mouseLocation
    let quartzPt = CGPoint(x: mouseLoc.x, y: primaryHeight - mouseLoc.y)
    guard pointRect.contains(quartzPt) else { return }

    let normX = min(1.0, max(0.0, Double((quartzPt.x - pointRect.origin.x) / pointRect.width)))
    let normY = min(1.0, max(0.0, Double((quartzPt.y - pointRect.origin.y) / pointRect.height)))
    let button = (event.type == .rightMouseDown) ? "right" : "left"
    let elapsedMs = currentElapsedMs()
    let evNumber = event.eventNumber

    eventLock.lock()
    defer { eventLock.unlock() }
    if evNumber != 0 && evNumber == lastClickEventNumber {
      return
    }
    lastClickEventNumber = evNumber
    guard recordedClickEvents.count < maxRecordedEvents else { return }
    recordedClickEvents.append([
      "timestampMs": elapsedMs,
      "x": normX,
      "y": normY,
      "button": button,
    ])
  }

  private func handleRecordedKeyDown(event: NSEvent) {
    guard recordKeystrokes, !checkStopped() else { return }
    if IsSecureEventInputEnabled() { return }
    stateLock.lock()
    let started = startTimestampNs > 0
    let paused = _isPaused
    stateLock.unlock()
    guard started, !paused else { return }

    let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
    let hasPrimaryModifier = flags.contains(.command) || flags.contains(.control) || flags.contains(.option)

    let keyCode = Int(event.keyCode)
    let specialLabel = Self.specialKeyLabel(for: keyCode)

    let finalKeyLabel: String
    if let special = specialLabel {
      finalKeyLabel = special
    } else if hasPrimaryModifier {
      guard let rawChars = event.charactersIgnoringModifiers, !rawChars.isEmpty else { return }
      let trimmed = rawChars.trimmingCharacters(in: .controlCharacters)
      guard let scalar = trimmed.unicodeScalars.first,
            scalar.value >= 0x20,
            scalar.value < 0xF700
      else {
        return
      }
      finalKeyLabel = trimmed.uppercased()
    } else {
      // Never record plain typing characters, even with Shift held alone.
      return
    }

    var keys: [String] = []
    if flags.contains(.control) { keys.append("⌃") }
    if flags.contains(.option) { keys.append("⌥") }
    if flags.contains(.shift) { keys.append("⇧") }
    if flags.contains(.command) { keys.append("⌘") }
    keys.append(finalKeyLabel)

    let displayLabel = keys.joined()
    let nowNs = DispatchTime.now().uptimeNanoseconds
    let elapsedMs = currentElapsedMs()

    eventLock.lock()
    defer { eventLock.unlock() }
    if displayLabel == lastKeystrokeLabel && nowNs >= lastKeystrokeMonotonicNs && (nowNs - lastKeystrokeMonotonicNs) < 120_000_000 {
      return
    }
    lastKeystrokeLabel = displayLabel
    lastKeystrokeMonotonicNs = nowNs
    guard recordedKeystrokeEvents.count < maxRecordedEvents else { return }
    recordedKeystrokeEvents.append([
      "timestampMs": elapsedMs,
      "keys": keys,
      "displayLabel": displayLabel,
    ])
  }

  private static func specialKeyLabel(for keyCode: Int) -> String? {
    switch keyCode {
    case Int(kVK_Return), Int(kVK_ANSI_KeypadEnter): return "↩"
    case Int(kVK_Tab): return "⇥"
    case Int(kVK_Space): return "Space"
    case Int(kVK_Delete), Int(kVK_ForwardDelete): return "⌫"
    case Int(kVK_Escape): return "⎋"
    case Int(kVK_LeftArrow): return "←"
    case Int(kVK_RightArrow): return "→"
    case Int(kVK_DownArrow): return "↓"
    case Int(kVK_UpArrow): return "↑"
    case Int(kVK_Home): return "Home"
    case Int(kVK_End): return "End"
    case Int(kVK_PageUp): return "PgUp"
    case Int(kVK_PageDown): return "PgDn"
    case Int(kVK_F1): return "F1"
    case Int(kVK_F2): return "F2"
    case Int(kVK_F3): return "F3"
    case Int(kVK_F4): return "F4"
    case Int(kVK_F5): return "F5"
    case Int(kVK_F6): return "F6"
    case Int(kVK_F7): return "F7"
    case Int(kVK_F8): return "F8"
    case Int(kVK_F9): return "F9"
    case Int(kVK_F10): return "F10"
    case Int(kVK_F11): return "F11"
    case Int(kVK_F12): return "F12"
    default: return nil
    }
  }
}

// MARK: - Companion Webcam Recorder & Floating Preview Bubble

// Gene - Dec, 26, 2026: thread-safe holder for combining screen and webcam stop results
private final class StopRecordingResultHolder: @unchecked Sendable {
  private let lock = NSLock()
  private var screenInfo: [String: Any]?
  private var webcamPath: String?

  func setScreenInfo(_ info: [String: Any]?) {
    lock.lock()
    screenInfo = info
    lock.unlock()
  }

  func setWebcamPath(_ path: String?) {
    lock.lock()
    webcamPath = path
    lock.unlock()
  }

  func snapshot() -> ([String: Any]?, String?) {
    lock.lock()
    let info = screenInfo
    let cam = webcamPath
    lock.unlock()
    return (info, cam)
  }
}

// Gene - Dec, 26, 2026: add MacWebcamRecorder to record pause-synced H.264 companion webcam MP4
private final class MacWebcamRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
  private let targetPath: String
  private let deviceId: String?
  private let elapsedMsProvider: @Sendable () -> Int
  private let isPausedProvider: @Sendable () -> Bool

  private let stateLock = NSLock()
  private let sampleQueue = DispatchQueue(label: "com.snipsnap.webcam.sample", qos: .userInteractive)
  private var captureSession: AVCaptureSession?
  private var videoOutput: AVCaptureVideoDataOutput?
  private var assetWriter: AVAssetWriter?
  private var videoInput: AVAssetWriterInput?
  private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
  private var isStopped: Bool = false
  private var didFailWriter: Bool = false
  private var wroteFrameCount: Int64 = 0
  private var lastAppendedPts: CMTime = CMTime(value: -1, timescale: 1000)

  init(
    targetPath: String,
    deviceId: String?,
    elapsedMsProvider: @escaping @Sendable () -> Int,
    isPausedProvider: @escaping @Sendable () -> Bool
  ) {
    self.targetPath = targetPath
    self.deviceId = deviceId
    self.elapsedMsProvider = elapsedMsProvider
    self.isPausedProvider = isPausedProvider
    super.init()
  }

  deinit {
    videoOutput?.setSampleBufferDelegate(nil, queue: nil)
    if captureSession?.isRunning == true {
      captureSession?.stopRunning()
    }
  }

  private func checkStopped() -> Bool {
    stateLock.lock()
    let val = isStopped
    stateLock.unlock()
    return val
  }

  private func markStoppedIfNeeded() -> Bool {
    stateLock.lock()
    if isStopped {
      stateLock.unlock()
      return false
    }
    isStopped = true
    stateLock.unlock()
    return true
  }

  private static func resolveDevice(preferredId: String?) -> AVCaptureDevice? {
    let deviceTypes: [AVCaptureDevice.DeviceType]
    if #available(macOS 14.0, *) {
      deviceTypes = [.builtInWideAngleCamera, .external]
    } else {
      deviceTypes = [.builtInWideAngleCamera, .externalUnknown]
    }
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: deviceTypes,
      mediaType: .video,
      position: .unspecified
    )
    if let wanted = preferredId, !wanted.isEmpty {
      if let match = discovery.devices.first(where: { $0.uniqueID == wanted }) {
        return match
      }
    }
    return AVCaptureDevice.default(for: .video) ?? discovery.devices.first
  }

  func prepareAndStart() -> AVCaptureSession? {
    guard !checkStopped() else { return nil }
    guard let device = Self.resolveDevice(preferredId: deviceId) else {
      NSLog("SnipSnap webcam: no video capture device available")
      return nil
    }
    guard let input = try? AVCaptureDeviceInput(device: device) else {
      NSLog("SnipSnap webcam: failed to open device input for %@", device.localizedName)
      return nil
    }

    let session = AVCaptureSession()
    session.beginConfiguration()
    if session.canSetSessionPreset(.hd1280x720) {
      session.sessionPreset = .hd1280x720
    } else if session.canSetSessionPreset(.medium) {
      session.sessionPreset = .medium
    }

    guard session.canAddInput(input) else {
      session.commitConfiguration()
      NSLog("SnipSnap webcam: cannot add camera input")
      return nil
    }
    session.addInput(input)

    let output = AVCaptureVideoDataOutput()
    output.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
    ]
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(self, queue: sampleQueue)
    guard session.canAddOutput(output) else {
      session.commitConfiguration()
      NSLog("SnipSnap webcam: cannot add video data output")
      return nil
    }
    session.addOutput(output)
    session.commitConfiguration()

    self.captureSession = session
    self.videoOutput = output

    let sessionBox = UncheckedSendableBox(value: session)
    sampleQueue.async { [weak self] in
      guard let self = self, !self.checkStopped() else { return }
      sessionBox.value.startRunning()
    }
    return session
  }

  private func setupWriter(width rawWidth: Int, height rawHeight: Int) -> Bool {
    let w = max(2, rawWidth & ~1)
    let h = max(2, rawHeight & ~1)
    let url = URL(fileURLWithPath: targetPath)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: url)

    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else {
      NSLog("SnipSnap webcam: failed to create AVAssetWriter")
      return false
    }

    let bitrate = max(1_500_000, w * h * 4)
    let videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: w,
      AVVideoHeightKey: h,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: bitrate,
        AVVideoMaxKeyFrameIntervalKey: 60,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
      ],
    ]
    let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    vInput.expectsMediaDataInRealTime = true

    let bufAttrs: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: w,
      kCVPixelBufferHeightKey as String: h,
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: vInput,
      sourcePixelBufferAttributes: bufAttrs
    )
    guard writer.canAdd(vInput) else {
      NSLog("SnipSnap webcam: writer rejected video input")
      return false
    }
    writer.add(vInput)
    guard writer.startWriting() else {
      NSLog("SnipSnap webcam: writer.startWriting failed: %@", writer.error?.localizedDescription ?? "unknown")
      return false
    }
    writer.startSession(atSourceTime: .zero)

    self.assetWriter = writer
    self.videoInput = vInput
    self.pixelBufferAdaptor = adaptor
    return true
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    guard !checkStopped(), !didFailWriter else { return }
    guard !isPausedProvider() else { return }
    guard CMSampleBufferDataIsReady(sampleBuffer),
          let pixBuf = CMSampleBufferGetImageBuffer(sampleBuffer)
    else { return }

    if assetWriter == nil {
      let w = CVPixelBufferGetWidth(pixBuf)
      let h = CVPixelBufferGetHeight(pixBuf)
      guard w >= 2, h >= 2, setupWriter(width: w, height: h) else {
        didFailWriter = true
        return
      }
    }

    guard let vInput = videoInput,
          let adaptor = pixelBufferAdaptor,
          vInput.isReadyForMoreMediaData
    else { return }

    let elapsedMs = elapsedMsProvider()
    var pts = CMTime(value: Int64(max(0, elapsedMs)), timescale: 1000)
    if pts <= lastAppendedPts {
      pts = CMTimeAdd(lastAppendedPts, CMTime(value: 1, timescale: 1000))
    }
    if adaptor.append(pixBuf, withPresentationTime: pts) {
      lastAppendedPts = pts
      wroteFrameCount += 1
    }
  }

  func stop(cancel: Bool, completion: @escaping @Sendable (String?) -> Void) {
    let completionBox = UncheckedSendableBox(value: completion)
    guard markStoppedIfNeeded() else {
      completionBox.value(nil)
      return
    }
    sampleQueue.async { [self] in
      self.videoOutput?.setSampleBufferDelegate(nil, queue: nil)
      if self.captureSession?.isRunning == true {
        self.captureSession?.stopRunning()
      }
      self.captureSession = nil
      self.videoOutput = nil

      guard let writer = self.assetWriter, let vInput = self.videoInput else {
        self.assetWriter = nil
        self.videoInput = nil
        self.pixelBufferAdaptor = nil
        try? FileManager.default.removeItem(atPath: self.targetPath)
        completionBox.value(nil)
        return
      }

      if cancel || self.wroteFrameCount == 0 {
        writer.cancelWriting()
        self.assetWriter = nil
        self.videoInput = nil
        self.pixelBufferAdaptor = nil
        try? FileManager.default.removeItem(atPath: self.targetPath)
        completionBox.value(nil)
        return
      }

      vInput.markAsFinished()
      let writerBox = UncheckedSendableBox(value: writer)
      writer.finishWriting { [self] in
        let finishedWriter = writerBox.value
        let ok = finishedWriter.status == .completed
        if !ok {
          NSLog("SnipSnap webcam writer failed: %@", finishedWriter.error?.localizedDescription ?? "unknown")
        }
        self.assetWriter = nil
        self.videoInput = nil
        self.pixelBufferAdaptor = nil

        let attrs = try? FileManager.default.attributesOfItem(atPath: self.targetPath)
        let fileSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        if !ok || fileSize <= 0 || self.wroteFrameCount <= 0 {
          try? FileManager.default.removeItem(atPath: self.targetPath)
          completionBox.value(nil)
          return
        }
        completionBox.value(self.targetPath)
      }
    }
  }
}

private final class WebcamPreviewContentView: NSView {
  override var mouseDownCanMoveWindow: Bool { true }
}

// Gene - Dec, 26, 2026: draggable circular non-activating preview bubble for live webcam recording
private final class WebcamPreviewPanel: NSPanel {
  private var previewLayer: AVCaptureVideoPreviewLayer?

  init(captureSession: AVCaptureSession, on screen: NSScreen, mirrored: Bool) {
    let diameter: CGFloat = 180.0
    let inset: CGFloat = 24.0
    let vf = screen.visibleFrame
    let contentRect = NSRect(
      x: vf.minX + inset,
      y: vf.minY + inset,
      width: diameter,
      height: diameter
    )
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .floating
    self.hasShadow = true
    self.ignoresMouseEvents = false
    self.hidesOnDeactivate = false
    self.isMovableByWindowBackground = true
    self.sharingType = .none
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

    let container = WebcamPreviewContentView(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
    container.wantsLayer = true
    container.layer?.cornerRadius = diameter / 2.0
    container.layer?.masksToBounds = true
    container.layer?.backgroundColor = NSColor.black.cgColor
    container.layer?.borderWidth = 2.0
    container.layer?.borderColor = NSColor(white: 1.0, alpha: 0.85).cgColor

    let pLayer = AVCaptureVideoPreviewLayer(session: captureSession)
    pLayer.frame = container.bounds
    pLayer.videoGravity = .resizeAspectFill
    pLayer.cornerRadius = diameter / 2.0
    pLayer.masksToBounds = true
    if mirrored {
      pLayer.transform = CATransform3DMakeScale(-1.0, 1.0, 1.0)
    }
    container.layer?.addSublayer(pLayer)
    self.previewLayer = pLayer
    self.contentView = container
    self.setFrame(contentRect, display: true)
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  func closeAndDetach() {
    previewLayer?.session = nil
    previewLayer?.removeFromSuperlayer()
    previewLayer = nil
    orderOut(nil)
  }
}

// MARK: - Draggable Live Recording HUD Pill

private class RecordingHudWindow: NSPanel {
  init(
    contentRect: NSRect,
    onTogglePause: @escaping () -> Void,
    onStop: @escaping () -> Void,
    onRestart: @escaping () -> Void,
    onToggleMicMute: @escaping () -> Void,
    onCancel: @escaping () -> Void
  ) {
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.isOpaque = false
    self.backgroundColor = .clear
    self.level = .floating
    self.hasShadow = true
    self.ignoresMouseEvents = false
    self.acceptsMouseMovedEvents = true
    self.hidesOnDeactivate = false
    self.sharingType = .none
    self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

    let view = RecordingHudView(
      frame: NSRect(origin: .zero, size: contentRect.size),
      onTogglePause: onTogglePause,
      onStop: onStop,
      onRestart: onRestart,
      onToggleMicMute: onToggleMicMute,
      onCancel: onCancel
    )
    self.contentView = view
    // Gene - Nov, 13, 2026: Ensure floating recording HUD pill stays on the recorded display.
    self.setFrame(contentRect, display: true)
  }

  // Gene - Nov, 13, 2026: Bypass AppKit constrainFrameRect so recording HUD on secondary monitors isn't pushed to main screen.
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  override var canBecomeKey: Bool { return true }
  override var canBecomeMain: Bool { return false }
}

private class RecordingHudView: NSView {
  private let onTogglePause: () -> Void
  private let onStop: () -> Void
  private let onRestart: () -> Void
  private let onToggleMicMute: () -> Void
  private let onCancel: () -> Void

  private var elapsedMs: Int = 0
  private var isPaused: Bool = false
  private var isMicEnabled: Bool = false
  private var isMicMuted: Bool = false

  private var hotKey: String = ""
  private var dragMouseStart: NSPoint = .zero
  private var dragWinOrigin: NSPoint = .zero
  private var isDraggingWindow: Bool = false

  private var micRect: NSRect = .zero
  private var pauseRect: NSRect = .zero
  private var restartRect: NSRect = .zero
  private var stopRect: NSRect = .zero
  private var cancelRect: NSRect = .zero

  private let bean = NSColor(red: 0.11, green: 0.075, blue: 0.05, alpha: 0.94)
  private let coffee = NSColor(red: 0.435, green: 0.306, blue: 0.216, alpha: 1.0)
  private let recordRed = NSColor(red: 0.85, green: 0.20, blue: 0.18, alpha: 1.0)

  init(
    frame: NSRect,
    onTogglePause: @escaping () -> Void,
    onStop: @escaping () -> Void,
    onRestart: @escaping () -> Void,
    onToggleMicMute: @escaping () -> Void,
    onCancel: @escaping () -> Void
  ) {
    self.onTogglePause = onTogglePause
    self.onStop = onStop
    self.onRestart = onRestart
    self.onToggleMicMute = onToggleMicMute
    self.onCancel = onCancel
    super.init(frame: frame)
    self.wantsLayer = true
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func update(elapsedMs: Int, isPaused: Bool, isMicEnabled: Bool, isMicMuted: Bool) {
    self.elapsedMs = elapsedMs
    self.isPaused = isPaused
    self.isMicEnabled = isMicEnabled
    self.isMicMuted = isMicMuted
    self.needsDisplay = true
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas {
      removeTrackingArea(area)
    }
    addTrackingArea(
      NSTrackingArea(
        rect: bounds,
        options: [.activeAlways, .mouseMoved, .inVisibleRect],
        owner: self,
        userInfo: nil
      )
    )
  }

  override func mouseMoved(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    var next = ""
    if !micRect.isEmpty && micRect.contains(pt) { next = "mic" }
    else if !pauseRect.isEmpty && pauseRect.contains(pt) { next = "pause" }
    else if !restartRect.isEmpty && restartRect.contains(pt) { next = "restart" }
    else if !stopRect.isEmpty && stopRect.contains(pt) { next = "stop" }
    else if !cancelRect.isEmpty && cancelRect.contains(pt) { next = "cancel" }
    if next != hotKey {
      hotKey = next
      needsDisplay = true
    }
  }

  override func mouseDown(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    if !micRect.isEmpty && micRect.contains(pt) { onToggleMicMute(); return }
    if !pauseRect.isEmpty && pauseRect.contains(pt) { onTogglePause(); return }
    if !restartRect.isEmpty && restartRect.contains(pt) { onRestart(); return }
    if !stopRect.isEmpty && stopRect.contains(pt) { onStop(); return }
    if !cancelRect.isEmpty && cancelRect.contains(pt) { onCancel(); return }

    isDraggingWindow = true
    dragMouseStart = NSEvent.mouseLocation
    dragWinOrigin = window?.frame.origin ?? .zero
  }

  override func mouseDragged(with event: NSEvent) {
    guard isDraggingWindow, let win = window else { return }
    let cur = NSEvent.mouseLocation
    let nextOrigin = NSPoint(
      x: dragWinOrigin.x + (cur.x - dragMouseStart.x),
      y: dragWinOrigin.y + (cur.y - dragMouseStart.y)
    )
    win.setFrameOrigin(nextOrigin)
  }

  override func mouseUp(with event: NSEvent) {
    isDraggingWindow = false
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)

    let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: bounds.height / 2, yRadius: bounds.height / 2)
    bean.setFill()
    bgPath.fill()
    NSColor(white: 1.0, alpha: 0.25).setStroke()
    bgPath.lineWidth = 1.0
    bgPath.stroke()

    let midY = bounds.midY

    // Drag grip dots
    NSColor(white: 1.0, alpha: 0.35).setFill()
    for col in 0..<2 {
      for row in 0..<3 {
        let dotBox = NSRect(x: 11 + CGFloat(col) * 4, y: midY - 6 + CGFloat(row) * 4.5, width: 2.2, height: 2.2)
        NSBezierPath(ovalIn: dotBox).fill()
      }
    }

    // Status dot
    let dotD: CGFloat = 9
    let dotRect = NSRect(x: 24, y: midY - dotD / 2, width: dotD, height: dotD)
    (isPaused ? NSColor.systemOrange : recordRed).setFill()
    NSBezierPath(ovalIn: dotRect).fill()

    // Timer readout
    let totalSecs = max(0, elapsedMs / 1000)
    let timeStr = String(format: "%02d:%02d", totalSecs / 60, totalSecs % 60) + (isPaused ? " II" : "")
    let timeAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .bold),
      .foregroundColor: NSColor.white
    ]
    let timeAttr = NSAttributedString(string: timeStr, attributes: timeAttrs)
    let timeSz = timeAttr.size()
    timeAttr.draw(at: NSPoint(x: 38, y: midY - timeSz.height / 2))

    // Cancel X button at right
    let btnH: CGFloat = 26
    let cancelD: CGFloat = 24
    let cancelX = bounds.maxX - cancelD - 8
    cancelRect = NSRect(x: cancelX, y: midY - cancelD / 2, width: cancelD, height: cancelD)
    (hotKey == "cancel" ? coffee : NSColor(white: 1.0, alpha: 0.15)).setFill()
    NSBezierPath(ovalIn: cancelRect).fill()
    let inset = cancelD * 0.32
    let xBox = cancelRect.insetBy(dx: inset, dy: inset)
    let cross = NSBezierPath()
    cross.move(to: NSPoint(x: xBox.minX, y: xBox.minY))
    cross.line(to: NSPoint(x: xBox.maxX, y: xBox.maxY))
    cross.move(to: NSPoint(x: xBox.minX, y: xBox.maxY))
    cross.line(to: NSPoint(x: xBox.maxX, y: xBox.minY))
    cross.lineWidth = 1.6
    cross.lineCapStyle = .round
    NSColor.white.setStroke()
    cross.stroke()

    let btnAttrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
      .foregroundColor: NSColor.white
    ]

    // Stop button
    let stopW: CGFloat = 62
    let stopX = cancelX - stopW - 6
    stopRect = NSRect(x: stopX, y: midY - btnH / 2, width: stopW, height: btnH)
    (hotKey == "stop" ? (recordRed.blended(withFraction: 0.25, of: .white) ?? recordRed) : recordRed).setFill()
    NSBezierPath(roundedRect: stopRect, xRadius: btnH / 2, yRadius: btnH / 2).fill()
    let stopAttr = NSAttributedString(string: "■ Stop", attributes: btnAttrs)
    let stopSz = stopAttr.size()
    stopAttr.draw(at: NSPoint(x: stopRect.midX - stopSz.width / 2, y: midY - stopSz.height / 2))

    // Restart button
    let restartW: CGFloat = 64
    let restartX = stopX - restartW - 6
    restartRect = NSRect(x: restartX, y: midY - btnH / 2, width: restartW, height: btnH)
    (hotKey == "restart" ? coffee : NSColor(white: 1.0, alpha: 0.16)).setFill()
    NSBezierPath(roundedRect: restartRect, xRadius: btnH / 2, yRadius: btnH / 2).fill()
    let restartAttr = NSAttributedString(string: "↺ Redo", attributes: btnAttrs)
    let restartSz = restartAttr.size()
    restartAttr.draw(at: NSPoint(x: restartRect.midX - restartSz.width / 2, y: midY - restartSz.height / 2))

    // Pause / Resume button
    let pauseW: CGFloat = 68
    let pauseX = restartX - pauseW - 6
    pauseRect = NSRect(x: pauseX, y: midY - btnH / 2, width: pauseW, height: btnH)
    (hotKey == "pause" ? coffee : NSColor(white: 1.0, alpha: 0.16)).setFill()
    NSBezierPath(roundedRect: pauseRect, xRadius: btnH / 2, yRadius: btnH / 2).fill()
    let pauseAttr = NSAttributedString(string: isPaused ? "▶ Play" : "❚❚ Pause", attributes: btnAttrs)
    let pauseSz = pauseAttr.size()
    pauseAttr.draw(at: NSPoint(x: pauseRect.midX - pauseSz.width / 2, y: midY - pauseSz.height / 2))

    // Live Mic Mute toggle button (always shown when mic enabled)
    if isMicEnabled {
      let micW: CGFloat = 58
      let micX = pauseX - micW - 6
      micRect = NSRect(x: micX, y: midY - btnH / 2, width: micW, height: btnH)
      let micFill = isMicMuted ? NSColor.systemOrange : (hotKey == "mic" ? coffee : NSColor(white: 1.0, alpha: 0.16))
      micFill.setFill()
      NSBezierPath(roundedRect: micRect, xRadius: btnH / 2, yRadius: btnH / 2).fill()
      let micAttr = NSAttributedString(string: isMicMuted ? "Muted" : "Mic On", attributes: btnAttrs)
      let micSz = micAttr.size()
      micAttr.draw(at: NSPoint(x: micRect.midX - micSz.width / 2, y: midY - micSz.height / 2))
    } else {
      micRect = .zero
    }
  }
}

// MARK: - 60fps Native Video Player Texture (AVPlayer + AVPlayerItemVideoOutput + FlutterTexture)

// Gene - Nov, 13, 2026: Declare @unchecked Sendable on MacVideoTexturePlayer (thread-safe via NSLock and main-queue player isolation) to silence Sendable closure warnings in async prepare().
// Old implementation:
// private final class MacVideoTexturePlayer: NSObject, FlutterTexture {
private final class MacVideoTexturePlayer: NSObject, FlutterTexture, @unchecked Sendable {
  private let videoURL: URL
  private weak var registry: FlutterTextureRegistry?
  private let onProgress: (Int64, Int, Bool) -> Void
  private let onCompleted: (Int64) -> Void

  private(set) var textureId: Int64 = -1
  private var player: AVPlayer?
  private var playerItem: AVPlayerItem?
  private var videoOutput: AVPlayerItemVideoOutput?
  private var endObserver: NSObjectProtocol?
  private var frameTimer: DispatchSourceTimer?
  private let pixelLock = NSLock()
  private var currentBuffer: CVPixelBuffer?
  private var lastProgressEmitNs: UInt64 = 0
  private var playbackSpeed: Float = 1.0
  private var isPlaying: Bool = false
  private var isDisposed: Bool = false
  private var totalDurationMs: Int = 0

  init(
    videoPath: String,
    registry: FlutterTextureRegistry,
    onProgress: @escaping (Int64, Int, Bool) -> Void,
    onCompleted: @escaping (Int64) -> Void
  ) {
    self.videoURL = URL(fileURLWithPath: videoPath)
    self.registry = registry
    self.onProgress = onProgress
    self.onCompleted = onCompleted
    super.init()
  }

  // Gene - Nov, 13, 2026: Replaced deprecated AVAsset.loadValuesAsynchronously / statusOfValue / duration / tracks / naturalSize / preferredTransform with async asset.load(...) APIs (macOS 13.0+).
  // Old implementation:
  // func prepare(completion: @escaping ([String: Any]?) -> Void) {
  //   let asset = AVURLAsset(url: videoURL)
  //   asset.loadValuesAsynchronously(forKeys: ["tracks", "duration"]) { [weak self] in
  //     guard let strongSelf = self, !strongSelf.isDisposed else {
  //       completion(nil)
  //       return
  //     }
  //     var loadErr: NSError?
  //     let status = asset.statusOfValue(forKey: "tracks", error: &loadErr)
  //     guard status == .loaded, let vTrack = asset.tracks(withMediaType: .video).first else {
  //       completion(nil)
  //       return
  //     }
  //
  //     let durMs = max(0, Int((CMTimeGetSeconds(asset.duration) * 1000.0).rounded()))
  //     strongSelf.totalDurationMs = durMs
  //     let transformed = vTrack.naturalSize.applying(vTrack.preferredTransform)
  //     let widthPx = max(1, Int(abs(transformed.width).rounded()))
  //     let heightPx = max(1, Int(abs(transformed.height).rounded()))
  //     let hasAudioTrack = !asset.tracks(withMediaType: .audio).isEmpty
  //
  //     let outputAttrs: [String: Any] = [
  //       kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
  //       kCVPixelBufferMetalCompatibilityKey as String: true,
  //       kCVPixelBufferIOSurfacePropertiesKey as String: [:]
  //     ]
  //     let vOut = AVPlayerItemVideoOutput(pixelBufferAttributes: outputAttrs)
  //     let item = AVPlayerItem(asset: asset)
  //     item.add(vOut)
  //
  //     DispatchQueue.main.async {
  //       guard let reg = strongSelf.registry, !strongSelf.isDisposed else {
  //         completion(nil)
  //         return
  //       }
  //       let pl = AVPlayer(playerItem: item)
  //       strongSelf.videoOutput = vOut
  //       strongSelf.playerItem = item
  //       strongSelf.player = pl
  //       let tid = reg.register(strongSelf)
  //       strongSelf.textureId = tid
  //
  //       strongSelf.endObserver = NotificationCenter.default.addObserver(
  //         forName: .AVPlayerItemDidPlayToEndTime,
  //         object: item,
  //         queue: .main
  //       ) { [weak self] _ in
  //         guard let innerSelf = self, !innerSelf.isDisposed else { return }
  //         innerSelf.isPlaying = false
  //         innerSelf.stopFrameTimer()
  //         innerSelf.pullCurrentFrame(forceProgress: true)
  //         innerSelf.onCompleted(innerSelf.textureId)
  //       }
  //
  //       // Pull initial frame at t = 0 once item is ready
  //       pl.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
  //         DispatchQueue.main.async {
  //           self?.pullCurrentFrame(forceProgress: true)
  //         }
  //       }
  //
  //       completion([
  //         "textureId": tid,
  //         "durationMs": durMs,
  //         "width": widthPx,
  //         "height": heightPx,
  //         "hasAudio": hasAudioTrack
  //       ])
  //     }
  //   }
  // }
  func prepare(completion: @escaping ([String: Any]?) -> Void) {
    let asset = AVURLAsset(url: videoURL)
    Task { [weak self] in
      guard let strongSelf = self, !strongSelf.isDisposed else {
        completion(nil)
        return
      }
      do {
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let vTrack = videoTracks.first, !strongSelf.isDisposed else {
          completion(nil)
          return
        }
        let rawDuration = try await asset.load(.duration)
        let natSize = try await vTrack.load(.naturalSize)
        let prefTransform = try await vTrack.load(.preferredTransform)
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []

        let durMs = max(0, Int((CMTimeGetSeconds(rawDuration) * 1000.0).rounded()))
        strongSelf.totalDurationMs = durMs
        let transformed = natSize.applying(prefTransform)
        let widthPx = max(1, Int(abs(transformed.width).rounded()))
        let heightPx = max(1, Int(abs(transformed.height).rounded()))
        let hasAudioTrack = !audioTracks.isEmpty

        let outputAttrs: [String: Any] = [
          kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
          kCVPixelBufferMetalCompatibilityKey as String: true,
          kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let vOut = AVPlayerItemVideoOutput(pixelBufferAttributes: outputAttrs)
        let item = AVPlayerItem(asset: asset)
        item.add(vOut)

        DispatchQueue.main.async {
          guard let reg = strongSelf.registry, !strongSelf.isDisposed else {
            completion(nil)
            return
          }
          let pl = AVPlayer(playerItem: item)
          strongSelf.videoOutput = vOut
          strongSelf.playerItem = item
          strongSelf.player = pl
          let tid = reg.register(strongSelf)
          strongSelf.textureId = tid

          strongSelf.endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
          ) { [weak self] _ in
            guard let innerSelf = self, !innerSelf.isDisposed else { return }
            innerSelf.isPlaying = false
            innerSelf.stopFrameTimer()
            innerSelf.pullCurrentFrame(forceProgress: true)
            innerSelf.onCompleted(innerSelf.textureId)
          }

          // Pull initial frame at t = 0 once item is ready
          pl.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
              self?.pullCurrentFrame(forceProgress: true)
            }
          }

          completion([
            "textureId": tid,
            "durationMs": durMs,
            "width": widthPx,
            "height": heightPx,
            "hasAudio": hasAudioTrack
          ])
        }
      } catch {
        completion(nil)
      }
    }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    pixelLock.lock()
    defer { pixelLock.unlock() }
    guard let buf = currentBuffer else { return nil }
    return Unmanaged.passRetained(buf)
  }

  func play() {
    guard !isDisposed, let pl = player else { return }
    if let cur = pl.currentItem?.currentTime(),
       totalDurationMs > 0,
       Int((CMTimeGetSeconds(cur) * 1000.0).rounded()) >= totalDurationMs - 30
    {
      pl.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
    }
    isPlaying = true
    pl.playImmediately(atRate: playbackSpeed)
    startFrameTimer()
  }

  func pause() {
    guard !isDisposed else { return }
    isPlaying = false
    player?.pause()
    stopFrameTimer()
    pullCurrentFrame(forceProgress: true)
  }

  func seek(toMs ms: Int64) {
    guard !isDisposed, let pl = player else { return }
    let clampedMs = max(Int64(0), min(Int64(max(0, totalDurationMs)), ms))
    let target = CMTime(value: clampedMs, timescale: 1000)
    pl.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      DispatchQueue.main.async {
        self?.pullCurrentFrame(forceProgress: true)
      }
    }
  }

  func setVolume(_ vol: Float) {
    player?.volume = max(0.0, min(1.0, vol))
  }

  func setMuted(_ muted: Bool) {
    player?.isMuted = muted
  }

  func setSpeed(_ speed: Float) {
    playbackSpeed = max(0.25, min(4.0, speed))
    if isPlaying {
      player?.rate = playbackSpeed
    }
  }

  private func startFrameTimer() {
    stopFrameTimer()
    let t = DispatchSource.makeTimerSource(queue: .main)
    t.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(2))
    t.setEventHandler { [weak self] in
      self?.pullCurrentFrame(forceProgress: false)
    }
    frameTimer = t
    t.resume()
  }

  private func stopFrameTimer() {
    frameTimer?.cancel()
    frameTimer = nil
  }

  private func pullCurrentFrame(forceProgress: Bool) {
    guard !isDisposed, let pl = player, let vOut = videoOutput else { return }
    let itemTime = vOut.itemTime(forHostTime: CACurrentMediaTime())
    let checkTime = itemTime.isValid ? itemTime : pl.currentTime()
    if vOut.hasNewPixelBuffer(forItemTime: checkTime),
       let pixBuf = vOut.copyPixelBuffer(forItemTime: checkTime, itemTimeForDisplay: nil)
    {
      pixelLock.lock()
      currentBuffer = pixBuf
      pixelLock.unlock()
      if textureId >= 0 {
        registry?.textureFrameAvailable(textureId)
      }
    }

    let nowNs = DispatchTime.now().uptimeNanoseconds
    if forceProgress || nowNs - lastProgressEmitNs >= 50_000_000 {
      lastProgressEmitNs = nowNs
      let posMs = max(0, min(totalDurationMs, Int((CMTimeGetSeconds(pl.currentTime()) * 1000.0).rounded())))
      onProgress(textureId, posMs, isPlaying)
    }
  }

  func dispose() {
    guard !isDisposed else { return }
    isDisposed = true
    isPlaying = false
    stopFrameTimer()
    if let obs = endObserver {
      NotificationCenter.default.removeObserver(obs)
      endObserver = nil
    }
    player?.pause()
    player = nil
    playerItem = nil
    videoOutput = nil
    pixelLock.lock()
    currentBuffer = nil
    pixelLock.unlock()
    if textureId >= 0 {
      registry?.unregisterTexture(textureId)
      textureId = -1
    }
  }
}

// Gene - Dec, 20, 2026: borderless floating pin panel with hover opacity controls and context menu
private final class PinnedImagePanel: NSPanel {
  let pinId: String
  private let naturalSize: NSSize
  private let pinView: PinnedImageView
  private var isAlwaysOnTop: Bool = true
  private var didClose: Bool = false

  var onClose: ((String) -> Void)?
  var onCloseAll: (() -> Void)?
  var hasMultiplePins: (() -> Bool)?

  init(
    pinId: String,
    image: NSImage,
    pngData: Data,
    contentRect: NSRect,
    naturalSize: NSSize,
    title: String?
  ) {
    self.pinId = pinId
    self.naturalSize = naturalSize
    self.pinView = PinnedImageView(image: image, pngData: pngData)
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .resizable],
      backing: .buffered,
      defer: false
    )

    if let title = title, !title.isEmpty {
      self.title = title
    } else {
      self.title = "Pinned Capture"
    }
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    isMovableByWindowBackground = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    contentAspectRatio = naturalSize
    let aspect = naturalSize.width / max(1.0, naturalSize.height)
    if aspect >= 1.0 {
      minSize = NSSize(width: 120.0, height: max(48.0, (120.0 / aspect).rounded()))
    } else {
      minSize = NSSize(width: max(48.0, (120.0 * aspect).rounded()), height: 120.0)
    }

    pinView.onRequestClose = { [weak self] in self?.performPinClose() }
    pinView.onRequestCloseAll = { [weak self] in self?.onCloseAll?() }
    pinView.onRequestResetSize = { [weak self] in self?.resetToNaturalSize() }
    pinView.onRequestToggleAlwaysOnTop = { [weak self] in self?.toggleAlwaysOnTop() }
    pinView.onRequestSetOpacity = { [weak self] value in self?.setOpacity(value) }
    pinView.currentOpacity = { [weak self] in self?.alphaValue ?? 1.0 }
    pinView.isAlwaysOnTopProvider = { [weak self] in self?.isAlwaysOnTop ?? true }
    pinView.hasMultiplePinsProvider = { [weak self] in self?.hasMultiplePins?() ?? false }

    contentView = pinView
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func cancelOperation(_ sender: Any?) {
    performPinClose()
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 53 {
      performPinClose()
      return
    }
    if event.modifierFlags.contains(.command),
       event.charactersIgnoringModifiers?.lowercased() == "w" {
      performPinClose()
      return
    }
    super.keyDown(with: event)
  }

  func setOpacity(_ value: CGFloat) {
    let clamped = max(0.25, min(1.0, value))
    alphaValue = clamped
    pinView.syncOpacitySlider(clamped)
  }

  func resetToNaturalSize() {
    let visible = screen?.visibleFrame ?? NSScreen.main?.visibleFrame
    var targetSize = naturalSize
    if let visible = visible {
      let maxW = visible.width * 0.9
      let maxH = visible.height * 0.9
      if targetSize.width > maxW || targetSize.height > maxH {
        let scale = min(maxW / targetSize.width, maxH / targetSize.height)
        targetSize = NSSize(width: (targetSize.width * scale).rounded(), height: (targetSize.height * scale).rounded())
      }
    }
    let topY = frame.maxY
    var originX = frame.minX
    var originY = topY - targetSize.height
    if let visible = visible {
      originX = max(visible.minX, min(originX, visible.maxX - targetSize.width))
      originY = max(visible.minY, min(originY, visible.maxY - targetSize.height))
    }
    setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: targetSize), display: true, animate: false)
  }

  func toggleAlwaysOnTop() {
    isAlwaysOnTop.toggle()
    level = isAlwaysOnTop ? .floating : .normal
  }

  func performPinClose() {
    guard !didClose else { return }
    didClose = true
    let cb = onClose
    onClose = nil
    orderOut(nil)
    close()
    cb?(pinId)
  }

  func closeWithoutCallback() {
    guard !didClose else { return }
    didClose = true
    onClose = nil
    orderOut(nil)
    close()
  }
}

private final class PinHudPillView: NSView {
  override var mouseDownCanMoveWindow: Bool { false }
}

private final class PinnedImageView: NSView {
  private let pngData: Data
  private let imageView: NSImageView
  private let hudPill: PinHudPillView
  private let opacitySlider: NSSlider
  private var trackingArea: NSTrackingArea?

  var onRequestClose: (() -> Void)?
  var onRequestCloseAll: (() -> Void)?
  var onRequestResetSize: (() -> Void)?
  var onRequestToggleAlwaysOnTop: (() -> Void)?
  var onRequestSetOpacity: ((CGFloat) -> Void)?
  var currentOpacity: (() -> CGFloat)?
  var isAlwaysOnTopProvider: (() -> Bool)?
  var hasMultiplePinsProvider: (() -> Bool)?

  init(image: NSImage, pngData: Data) {
    self.pngData = pngData
    self.imageView = NSImageView()
    self.hudPill = PinHudPillView()
    self.opacitySlider = NSSlider(value: 1.0, minValue: 0.25, maxValue: 1.0, target: nil, action: nil)
    super.init(frame: .zero)

    wantsLayer = true
    layer?.cornerRadius = 8
    layer?.masksToBounds = true
    layer?.borderWidth = 1
    layer?.borderColor = NSColor(white: 1.0, alpha: 0.22).cgColor

    imageView.image = image
    imageView.imageScaling = .scaleProportionallyUpOrDown
    imageView.translatesAutoresizingMaskIntoConstraints = false
    imageView.unregisterDraggedTypes()
    addSubview(imageView)

    hudPill.wantsLayer = true
    hudPill.layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.82).cgColor
    hudPill.layer?.cornerRadius = 13
    hudPill.layer?.borderWidth = 0.5
    hudPill.layer?.borderColor = NSColor(white: 1.0, alpha: 0.16).cgColor
    hudPill.translatesAutoresizingMaskIntoConstraints = false
    hudPill.alphaValue = 0
    hudPill.isHidden = true
    addSubview(hudPill)

    opacitySlider.target = self
    opacitySlider.action = #selector(handleOpacitySlider(_:))
    opacitySlider.isContinuous = true
    opacitySlider.translatesAutoresizingMaskIntoConstraints = false
    opacitySlider.toolTip = "Opacity"
    hudPill.addSubview(opacitySlider)

    let copyButton = makeHudButton(
      symbolName: "doc.on.doc",
      fallbackTitle: "Copy",
      toolTip: "Copy Image",
      action: #selector(handleCopyImage)
    )
    let closeButton = makeHudButton(
      symbolName: "xmark",
      fallbackTitle: "x",
      toolTip: "Close Pin",
      action: #selector(handleClosePin)
    )
    hudPill.addSubview(copyButton)
    hudPill.addSubview(closeButton)

    NSLayoutConstraint.activate([
      imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
      imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
      imageView.topAnchor.constraint(equalTo: topAnchor),
      imageView.bottomAnchor.constraint(equalTo: bottomAnchor),

      hudPill.topAnchor.constraint(equalTo: topAnchor, constant: 8),
      hudPill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
      hudPill.heightAnchor.constraint(equalToConstant: 26),

      opacitySlider.leadingAnchor.constraint(equalTo: hudPill.leadingAnchor, constant: 8),
      opacitySlider.centerYAnchor.constraint(equalTo: hudPill.centerYAnchor),
      opacitySlider.widthAnchor.constraint(equalToConstant: 72),

      copyButton.leadingAnchor.constraint(equalTo: opacitySlider.trailingAnchor, constant: 6),
      copyButton.centerYAnchor.constraint(equalTo: hudPill.centerYAnchor),
      copyButton.widthAnchor.constraint(equalToConstant: 22),
      copyButton.heightAnchor.constraint(equalToConstant: 22),

      closeButton.leadingAnchor.constraint(equalTo: copyButton.trailingAnchor, constant: 2),
      closeButton.trailingAnchor.constraint(equalTo: hudPill.trailingAnchor, constant: -6),
      closeButton.centerYAnchor.constraint(equalTo: hudPill.centerYAnchor),
      closeButton.widthAnchor.constraint(equalToConstant: 22),
      closeButton.heightAnchor.constraint(equalToConstant: 22),
    ])
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  private func makeHudButton(
    symbolName: String,
    fallbackTitle: String,
    toolTip: String,
    action: Selector
  ) -> NSButton {
    let button: NSButton
    if #available(macOS 11.0, *),
       let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: toolTip) {
      button = NSButton(image: symbol, target: self, action: action)
      button.imagePosition = .imageOnly
    } else {
      button = NSButton(title: fallbackTitle, target: self, action: action)
    }
    button.isBordered = false
    button.contentTintColor = .white
    button.toolTip = toolTip
    button.translatesAutoresizingMaskIntoConstraints = false
    return button
  }

  override var mouseDownCanMoveWindow: Bool { false }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let hit = super.hitTest(point)
    return hit === imageView ? self : hit
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = trackingArea {
      removeTrackingArea(existing)
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    hudPill.isHidden = false
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.12
      hudPill.animator().alphaValue = 1
    }
  }

  override func mouseExited(with event: NSEvent) {
    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = 0.12
      hudPill.animator().alphaValue = 0
    }, completionHandler: { [weak self] in
      guard let self = self, self.hudPill.alphaValue <= 0.01 else { return }
      self.hudPill.isHidden = true
    })
  }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    if !hudPill.isHidden && hudPill.frame.contains(point) {
      super.mouseDown(with: event)
      return
    }
    if event.clickCount == 2 {
      onRequestClose?()
      return
    }
    window?.performDrag(with: event)
  }

  override func menu(for event: NSEvent) -> NSMenu? {
    let menu = NSMenu()
    let opacity = currentOpacity?() ?? 1.0
    for pct in [100, 80, 60, 40] {
      let item = NSMenuItem(
        title: "Opacity \(pct)%",
        action: #selector(handleOpacityMenuItem(_:)),
        keyEquivalent: ""
      )
      item.target = self
      item.tag = pct
      let targetValue = CGFloat(pct) / 100.0
      item.state = abs(opacity - targetValue) < 0.03 ? .on : .off
      menu.addItem(item)
    }

    menu.addItem(.separator())

    let resetItem = NSMenuItem(title: "Reset Size", action: #selector(handleResetSize), keyEquivalent: "")
    resetItem.target = self
    menu.addItem(resetItem)

    let copyItem = NSMenuItem(title: "Copy Image", action: #selector(handleCopyImage), keyEquivalent: "")
    copyItem.target = self
    menu.addItem(copyItem)

    let topItem = NSMenuItem(title: "Always on Top", action: #selector(handleToggleAlwaysOnTop), keyEquivalent: "")
    topItem.target = self
    topItem.state = (isAlwaysOnTopProvider?() ?? true) ? .on : .off
    menu.addItem(topItem)

    menu.addItem(.separator())

    let closeItem = NSMenuItem(title: "Close Pin", action: #selector(handleClosePin), keyEquivalent: "")
    closeItem.target = self
    menu.addItem(closeItem)

    if hasMultiplePinsProvider?() ?? false {
      let closeAllItem = NSMenuItem(title: "Close All Pins", action: #selector(handleCloseAllPins), keyEquivalent: "")
      closeAllItem.target = self
      menu.addItem(closeAllItem)
    }
    return menu
  }

  func syncOpacitySlider(_ value: CGFloat) {
    opacitySlider.doubleValue = Double(value)
  }

  @objc private func handleOpacitySlider(_ sender: NSSlider) {
    onRequestSetOpacity?(CGFloat(sender.doubleValue))
  }

  @objc private func handleOpacityMenuItem(_ sender: NSMenuItem) {
    let value = CGFloat(sender.tag) / 100.0
    onRequestSetOpacity?(value)
  }

  @objc private func handleResetSize() {
    onRequestResetSize?()
  }

  @objc private func handleCopyImage() {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setData(pngData, forType: .png)
  }

  @objc private func handleToggleAlwaysOnTop() {
    onRequestToggleAlwaysOnTop?()
  }

  @objc private func handleClosePin() {
    onRequestClose?()
  }

  @objc private func handleCloseAllPins() {
    onRequestCloseAll?()
  }
}

// MARK: - Quick-Access Floating Overlay

// Gene - Dec, 26, 2026: non-activating quick-access floating card stack with hover-paused auto-dismiss and file drag-out
private final class QuickAccessOverlayController {
  private struct CardEntry {
    let id: String
    let panel: QuickAccessOverlayPanel
    let view: QuickAccessOverlayView
  }

  private static let cardSize = NSSize(width: 300, height: 216)
  private static let screenInset: CGFloat = 16
  private static let cardGap: CGFloat = 12

  private var cards: [CardEntry] = []
  private weak var anchorScreen: NSScreen?
  var onAction: ((String, String) -> Void)?

  var isEmpty: Bool {
    cards.isEmpty
  }

  func showCard(
    id: String,
    image: NSImage,
    imagePath: String,
    title: String,
    isDark: Bool,
    autoDismissSeconds: Int,
    maxVisibleCards: Int,
    initialBadge: String?
  ) {
    if cards.contains(where: { $0.id == id }) {
      dismissCard(id: id, notifyDart: false, animate: false)
    }

    let mouseLoc = NSEvent.mouseLocation
    let targetScreen = NSScreen.screens.first(where: {
      NSMouseInRect(mouseLoc, $0.frame, false) || $0.frame.contains(mouseLoc)
    }) ?? NSScreen.main ?? NSScreen.screens.first
    anchorScreen = targetScreen

    let cap = max(1, maxVisibleCards)
    while cards.count >= cap {
      let oldest = cards.removeFirst()
      oldest.view.prepareForDismiss()
      oldest.panel.orderOut(nil)
      oldest.panel.close()
      onAction?(oldest.id, "dismissed")
    }

    let visible = targetScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    let startFrame = NSRect(
      x: visible.maxX - Self.screenInset - Self.cardSize.width,
      y: visible.minY + Self.screenInset - 16,
      width: Self.cardSize.width,
      height: Self.cardSize.height
    )

    let view = QuickAccessOverlayView(
      frame: NSRect(origin: .zero, size: Self.cardSize),
      image: image,
      imagePath: imagePath,
      title: title,
      isDark: isDark,
      autoDismissSeconds: autoDismissSeconds
    )
    view.onAction = { [weak self] action in
      guard let self = self else { return }
      if action == "dismissed" {
        self.dismissCard(id: id, notifyDart: true)
      } else {
        self.onAction?(id, action)
      }
    }

    let panel = QuickAccessOverlayPanel(contentRect: startFrame, title: title, contentView: view)
    panel.alphaValue = 0
    cards.append(CardEntry(id: id, panel: panel, view: view))

    if let badge = initialBadge, !badge.isEmpty {
      view.showFeedback(badge)
    }

    panel.orderFrontRegardless()
    relayoutCards(animated: true, fadeInPanel: panel)
  }

  func dismissCard(id: String, notifyDart: Bool, animate: Bool = true) {
    guard let idx = cards.firstIndex(where: { $0.id == id }) else { return }
    let entry = cards.remove(at: idx)
    entry.view.prepareForDismiss()

    if animate {
      let panelToClose = entry.panel
      NSAnimationContext.runAnimationGroup({ ctx in
        ctx.duration = 0.14
        panelToClose.animator().alphaValue = 0
      }, completionHandler: {
        panelToClose.orderOut(nil)
        panelToClose.close()
      })
      relayoutCards(animated: true)
    } else {
      entry.panel.orderOut(nil)
      entry.panel.close()
      relayoutCards(animated: false)
    }

    if notifyDart {
      onAction?(id, "dismissed")
    }
  }

  func dismissAll(notifyDart: Bool) {
    guard !cards.isEmpty else { return }
    let snapshot = cards
    cards.removeAll()
    for entry in snapshot {
      entry.view.prepareForDismiss()
      entry.panel.orderOut(nil)
      entry.panel.close()
      if notifyDart {
        onAction?(entry.id, "dismissed")
      }
    }
  }

  func showFeedback(id: String, message: String) {
    guard let entry = cards.first(where: { $0.id == id }) else { return }
    entry.view.showFeedback(message)
  }

  func setTheme(isDark: Bool) {
    for entry in cards {
      entry.view.applyTheme(isDark: isDark)
    }
  }

  private func relayoutCards(animated: Bool, fadeInPanel: QuickAccessOverlayPanel? = nil) {
    guard !cards.isEmpty else { return }
    let screen = anchorScreen ?? NSScreen.main ?? NSScreen.screens.first
    let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    let targetX = visible.maxX - Self.screenInset - Self.cardSize.width

    // Stack newest card at bottom-right and push older cards upward.
    let total = cards.count
    if animated {
      NSAnimationContext.runAnimationGroup { ctx in
        ctx.duration = 0.18
        ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
        for (idx, entry) in cards.enumerated() {
          let indexFromBottom = total - 1 - idx
          let targetY = visible.minY + Self.screenInset
            + CGFloat(indexFromBottom) * (Self.cardSize.height + Self.cardGap)
          let frame = NSRect(origin: NSPoint(x: targetX, y: targetY), size: Self.cardSize)
          entry.panel.animator().setFrame(frame, display: true)
          if entry.panel === fadeInPanel {
            entry.panel.animator().alphaValue = 1
          }
        }
      }
    } else {
      for (idx, entry) in cards.enumerated() {
        let indexFromBottom = total - 1 - idx
        let targetY = visible.minY + Self.screenInset
          + CGFloat(indexFromBottom) * (Self.cardSize.height + Self.cardGap)
        let frame = NSRect(origin: NSPoint(x: targetX, y: targetY), size: Self.cardSize)
        entry.panel.setFrame(frame, display: true)
        if entry.panel === fadeInPanel {
          entry.panel.alphaValue = 1
        }
      }
    }
  }
}

private final class QuickAccessOverlayPanel: NSPanel {
  init(contentRect: NSRect, title: String, contentView: QuickAccessOverlayView) {
    super.init(
      contentRect: contentRect,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: false
    )
    self.title = title.isEmpty ? "SnipSnap Quick Access" : title
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    isOpaque = false
    backgroundColor = .clear
    hasShadow = true
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    self.contentView = contentView
  }

  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }

  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }
}

private struct QuickAccessPalette {
  let surface: NSColor
  let border: NSColor
  let previewBackground: NSColor
  let ink: NSColor
  let inkMuted: NSColor
  let hoverFill: NSColor
  let badgeFill: NSColor
  let badgeText: NSColor

  static func forMode(isDark: Bool) -> QuickAccessPalette {
    if isDark {
      return QuickAccessPalette(
        surface: NSColor(red: 0x16 / 255.0, green: 0x16 / 255.0, blue: 0x16 / 255.0, alpha: 1.0),
        border: NSColor(red: 0x2C / 255.0, green: 0x2C / 255.0, blue: 0x2C / 255.0, alpha: 1.0),
        previewBackground: NSColor(red: 0x0E / 255.0, green: 0x0E / 255.0, blue: 0x0E / 255.0, alpha: 1.0),
        ink: NSColor(red: 0xF2 / 255.0, green: 0xF2 / 255.0, blue: 0xF2 / 255.0, alpha: 1.0),
        inkMuted: NSColor(red: 0xA0 / 255.0, green: 0xA0 / 255.0, blue: 0xA0 / 255.0, alpha: 1.0),
        hoverFill: NSColor(red: 0x22 / 255.0, green: 0x22 / 255.0, blue: 0x22 / 255.0, alpha: 1.0),
        badgeFill: NSColor(red: 0xF2 / 255.0, green: 0xF2 / 255.0, blue: 0xF2 / 255.0, alpha: 0.94),
        badgeText: NSColor(red: 0x14 / 255.0, green: 0x14 / 255.0, blue: 0x14 / 255.0, alpha: 1.0)
      )
    }
    return QuickAccessPalette(
      surface: NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
      border: NSColor(red: 0xE5 / 255.0, green: 0xE5 / 255.0, blue: 0xE5 / 255.0, alpha: 1.0),
      previewBackground: NSColor(red: 0xF7 / 255.0, green: 0xF7 / 255.0, blue: 0xF7 / 255.0, alpha: 1.0),
      ink: NSColor(red: 0x14 / 255.0, green: 0x14 / 255.0, blue: 0x14 / 255.0, alpha: 1.0),
      inkMuted: NSColor(red: 0x66 / 255.0, green: 0x66 / 255.0, blue: 0x66 / 255.0, alpha: 1.0),
      hoverFill: NSColor(red: 0xF4 / 255.0, green: 0xF4 / 255.0, blue: 0xF4 / 255.0, alpha: 1.0),
      badgeFill: NSColor(red: 0x14 / 255.0, green: 0x14 / 255.0, blue: 0x14 / 255.0, alpha: 0.90),
      badgeText: NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    )
  }
}

private final class QuickAccessActionButton: NSView {
  private let iconView = NSImageView()
  private let titleLabel = NSTextField(labelWithString: "")
  private var trackingArea: NSTrackingArea?
  private var isHovered = false
  private var isPressed = false
  private var palette: QuickAccessPalette

  var onTap: (() -> Void)?

  init(title: String, symbolName: String, fallbackSymbol: String, palette: QuickAccessPalette) {
    self.palette = palette
    super.init(frame: .zero)

    wantsLayer = true
    layer?.cornerRadius = 6
    layer?.masksToBounds = true
    toolTip = title

    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(title)

    if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: title) {
      let cfg = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
      iconView.image = symbol.withSymbolConfiguration(cfg) ?? symbol
    } else {
      iconView.isHidden = true
    }
    iconView.imageScaling = .scaleProportionallyDown
    iconView.translatesAutoresizingMaskIntoConstraints = false
    iconView.unregisterDraggedTypes()
    addSubview(iconView)

    titleLabel.stringValue = iconView.isHidden ? "\(fallbackSymbol) \(title)" : title
    titleLabel.font = NSFont.systemFont(ofSize: 10, weight: .medium)
    titleLabel.alignment = .center
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.translatesAutoresizingMaskIntoConstraints = false
    addSubview(titleLabel)

    NSLayoutConstraint.activate([
      iconView.topAnchor.constraint(equalTo: topAnchor, constant: 6),
      iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
      iconView.widthAnchor.constraint(equalToConstant: 18),
      iconView.heightAnchor.constraint(equalToConstant: 18),

      titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 2),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
      titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
      titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),
    ])

    applyPalette(palette)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  deinit {
    cleanupTracking()
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  func cleanupTracking() {
    if let existing = trackingArea {
      removeTrackingArea(existing)
      trackingArea = nil
    }
  }

  func applyPalette(_ palette: QuickAccessPalette) {
    self.palette = palette
    iconView.contentTintColor = palette.ink
    titleLabel.textColor = palette.inkMuted
    updateBackground()
  }

  private func updateBackground() {
    if isPressed {
      layer?.backgroundColor = palette.hoverFill.withAlphaComponent(0.95).cgColor
      titleLabel.textColor = palette.ink
    } else if isHovered {
      layer?.backgroundColor = palette.hoverFill.cgColor
      titleLabel.textColor = palette.ink
    } else {
      layer?.backgroundColor = NSColor.clear.cgColor
      titleLabel.textColor = palette.inkMuted
    }
  }

  // Gene - Dec, 26, 2026: route icon and label hits to the button so acceptsFirstMouse applies
  override func hitTest(_ point: NSPoint) -> NSView? {
    return super.hitTest(point) != nil ? self : nil
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    cleanupTracking()
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    updateBackground()
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    isPressed = false
    updateBackground()
  }

  override func mouseDown(with event: NSEvent) {
    isPressed = true
    updateBackground()
  }

  override func mouseUp(with event: NSEvent) {
    let wasPressed = isPressed
    isPressed = false
    updateBackground()
    guard wasPressed else { return }
    let pt = convert(event.locationInWindow, from: nil)
    if bounds.contains(pt) {
      onTap?()
    }
  }
}

private final class QuickAccessCloseButton: NSView {
  private let iconView = NSImageView()
  private let fallbackLabel = NSTextField(labelWithString: "x")
  private var trackingArea: NSTrackingArea?
  private var isHovered = false
  private var isPressed = false

  var onTap: (() -> Void)?

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    layer?.cornerRadius = 11
    layer?.masksToBounds = true
    layer?.borderWidth = 0.5
    layer?.borderColor = NSColor(white: 1.0, alpha: 0.2).cgColor
    toolTip = "Dismiss"

    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel("Dismiss")

    if let symbol = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Dismiss") {
      let cfg = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
      iconView.image = symbol.withSymbolConfiguration(cfg) ?? symbol
      iconView.contentTintColor = .white
      iconView.imageScaling = .scaleProportionallyDown
      iconView.translatesAutoresizingMaskIntoConstraints = false
      iconView.unregisterDraggedTypes()
      addSubview(iconView)
      NSLayoutConstraint.activate([
        iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
        iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
        iconView.widthAnchor.constraint(equalToConstant: 12),
        iconView.heightAnchor.constraint(equalToConstant: 12),
      ])
    } else {
      fallbackLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
      fallbackLabel.textColor = .white
      fallbackLabel.alignment = .center
      fallbackLabel.translatesAutoresizingMaskIntoConstraints = false
      addSubview(fallbackLabel)
      NSLayoutConstraint.activate([
        fallbackLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
        fallbackLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
      ])
    }
    updateBackground()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  deinit {
    cleanupTracking()
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  func cleanupTracking() {
    if let existing = trackingArea {
      removeTrackingArea(existing)
      trackingArea = nil
    }
  }

  private func updateBackground() {
    if isPressed {
      layer?.backgroundColor = NSColor(white: 0.04, alpha: 0.96).cgColor
    } else if isHovered {
      layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.92).cgColor
    } else {
      layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.78).cgColor
    }
  }

  // Gene - Dec, 26, 2026: route close icon hits to the button so acceptsFirstMouse applies
  override func hitTest(_ point: NSPoint) -> NSView? {
    return super.hitTest(point) != nil ? self : nil
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    cleanupTracking()
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    updateBackground()
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    isPressed = false
    updateBackground()
  }

  override func mouseDown(with event: NSEvent) {
    isPressed = true
    updateBackground()
  }

  override func mouseUp(with event: NSEvent) {
    let wasPressed = isPressed
    isPressed = false
    updateBackground()
    guard wasPressed else { return }
    let pt = convert(event.locationInWindow, from: nil)
    if bounds.contains(pt) {
      onTap?()
    }
  }
}

private final class QuickAccessOverlayView: NSView, NSDraggingSource {
  private let image: NSImage
  private let imagePath: String
  private let totalSeconds: TimeInterval
  private var remainingSeconds: TimeInterval
  private var palette: QuickAccessPalette

  private let previewContainer = NSView()
  private let previewImageView = NSImageView()
  private let closeButton = QuickAccessCloseButton(frame: .zero)
  private let badgeContainer = NSView()
  private let badgeLabel = NSTextField(labelWithString: "")
  private let actionStrip = NSStackView()
  private var actionButtons: [QuickAccessActionButton] = []
  private let progressFill = NSView()
  private var progressWidthConstraint: NSLayoutConstraint?

  private var trackingArea: NSTrackingArea?
  private var dismissTimer: Timer?
  private var feedbackTimer: Timer?
  private var lastTickDate: Date?
  private var isHovered = false
  private var isDraggingFile = false
  private var isCleanedUp = false

  private var mouseDownInPreview = false
  private var didStartDrag = false
  private var dragStartPoint: NSPoint?

  var onAction: ((String) -> Void)?

  init(
    frame: NSRect,
    image: NSImage,
    imagePath: String,
    title: String,
    isDark: Bool,
    autoDismissSeconds: Int
  ) {
    self.image = image
    self.imagePath = imagePath
    self.totalSeconds = TimeInterval(max(0, autoDismissSeconds))
    self.remainingSeconds = TimeInterval(max(0, autoDismissSeconds))
    self.palette = QuickAccessPalette.forMode(isDark: isDark)
    super.init(frame: frame)

    wantsLayer = true
    layer?.cornerRadius = 12
    layer?.masksToBounds = true
    layer?.borderWidth = 1

    setAccessibilityElement(false)
    setAccessibilityLabel(title)

    setupHierarchy()
    applyTheme(isDark: isDark)
    startAutoDismissTimerIfNeeded()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  deinit {
    prepareForDismiss()
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }

  private func setupHierarchy() {
    previewContainer.wantsLayer = true
    previewContainer.layer?.cornerRadius = 8
    previewContainer.layer?.masksToBounds = true
    previewContainer.layer?.borderWidth = 1
    previewContainer.translatesAutoresizingMaskIntoConstraints = false
    addSubview(previewContainer)

    previewImageView.image = image
    previewImageView.imageScaling = .scaleProportionallyUpOrDown
    previewImageView.translatesAutoresizingMaskIntoConstraints = false
    previewImageView.unregisterDraggedTypes()
    previewContainer.addSubview(previewImageView)

    closeButton.translatesAutoresizingMaskIntoConstraints = false
    closeButton.alphaValue = 0
    closeButton.isHidden = true
    closeButton.onTap = { [weak self] in
      self?.onAction?("dismissed")
    }
    previewContainer.addSubview(closeButton)

    badgeContainer.wantsLayer = true
    badgeContainer.layer?.cornerRadius = 11
    badgeContainer.layer?.masksToBounds = true
    badgeContainer.alphaValue = 0
    badgeContainer.isHidden = true
    badgeContainer.translatesAutoresizingMaskIntoConstraints = false
    previewContainer.addSubview(badgeContainer)

    badgeLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    badgeLabel.alignment = .center
    badgeLabel.translatesAutoresizingMaskIntoConstraints = false
    badgeContainer.addSubview(badgeLabel)

    actionStrip.orientation = .horizontal
    actionStrip.distribution = .fillEqually
    actionStrip.spacing = 4
    actionStrip.translatesAutoresizingMaskIntoConstraints = false
    addSubview(actionStrip)

    let actions: [(title: String, action: String, symbol: String, fallback: String)] = [
      ("Copy", "copy", "doc.on.doc", "C"),
      ("Edit", "edit", "pencil", "E"),
      ("Pin", "pin", "pin", "P"),
      ("OCR", "ocr", "text.viewfinder", "T"),
      ("Save", "save", "square.and.arrow.down", "S"),
    ]
    for item in actions {
      let button = QuickAccessActionButton(
        title: item.title,
        symbolName: item.symbol,
        fallbackSymbol: item.fallback,
        palette: palette
      )
      button.onTap = { [weak self] in
        self?.onAction?(item.action)
      }
      actionButtons.append(button)
      actionStrip.addArrangedSubview(button)
    }

    progressFill.wantsLayer = true
    progressFill.translatesAutoresizingMaskIntoConstraints = false
    progressFill.isHidden = totalSeconds <= 0
    addSubview(progressFill)

    let initialWidth = totalSeconds > 0 ? frame.width : 0
    let widthConstraint = progressFill.widthAnchor.constraint(equalToConstant: initialWidth)
    progressWidthConstraint = widthConstraint

    NSLayoutConstraint.activate([
      previewContainer.topAnchor.constraint(equalTo: topAnchor, constant: 10),
      previewContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      previewContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      previewContainer.heightAnchor.constraint(equalToConstant: 140),

      previewImageView.topAnchor.constraint(equalTo: previewContainer.topAnchor),
      previewImageView.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor),
      previewImageView.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
      previewImageView.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor),

      closeButton.topAnchor.constraint(equalTo: previewContainer.topAnchor, constant: 6),
      closeButton.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor, constant: -6),
      closeButton.widthAnchor.constraint(equalToConstant: 22),
      closeButton.heightAnchor.constraint(equalToConstant: 22),

      badgeContainer.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: -8),
      badgeContainer.centerXAnchor.constraint(equalTo: previewContainer.centerXAnchor),
      badgeContainer.heightAnchor.constraint(equalToConstant: 22),

      badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 10),
      badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -10),
      badgeLabel.centerYAnchor.constraint(equalTo: badgeContainer.centerYAnchor),

      actionStrip.topAnchor.constraint(equalTo: previewContainer.bottomAnchor, constant: 6),
      actionStrip.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
      actionStrip.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
      actionStrip.heightAnchor.constraint(equalToConstant: 50),

      progressFill.leadingAnchor.constraint(equalTo: leadingAnchor),
      progressFill.bottomAnchor.constraint(equalTo: bottomAnchor),
      progressFill.heightAnchor.constraint(equalToConstant: 2),
      widthConstraint,
    ])
  }

  func applyTheme(isDark: Bool) {
    palette = QuickAccessPalette.forMode(isDark: isDark)
    layer?.backgroundColor = palette.surface.cgColor
    layer?.borderColor = palette.border.cgColor
    previewContainer.layer?.backgroundColor = palette.previewBackground.cgColor
    previewContainer.layer?.borderColor = palette.border.cgColor
    badgeContainer.layer?.backgroundColor = palette.badgeFill.cgColor
    badgeLabel.textColor = palette.badgeText
    progressFill.layer?.backgroundColor = palette.ink.withAlphaComponent(0.85).cgColor
    for button in actionButtons {
      button.applyPalette(palette)
    }
  }

  func showFeedback(_ message: String) {
    feedbackTimer?.invalidate()
    feedbackTimer = nil

    badgeLabel.stringValue = message
    badgeContainer.isHidden = false
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.12
      badgeContainer.animator().alphaValue = 1
    }

    let timer = Timer(timeInterval: 1.5, repeats: false) { [weak self] _ in
      guard let self = self, !self.isCleanedUp else { return }
      NSAnimationContext.runAnimationGroup({ ctx in
        ctx.duration = 0.16
        self.badgeContainer.animator().alphaValue = 0
      }, completionHandler: { [weak self] in
        guard let self = self, self.badgeContainer.alphaValue <= 0.01 else { return }
        self.badgeContainer.isHidden = true
      })
    }
    RunLoop.main.add(timer, forMode: .common)
    feedbackTimer = timer
  }

  func prepareForDismiss() {
    guard !isCleanedUp else { return }
    isCleanedUp = true
    dismissTimer?.invalidate()
    dismissTimer = nil
    feedbackTimer?.invalidate()
    feedbackTimer = nil
    if let existing = trackingArea {
      removeTrackingArea(existing)
      trackingArea = nil
    }
    closeButton.cleanupTracking()
    for button in actionButtons {
      button.cleanupTracking()
    }
  }

  private func startAutoDismissTimerIfNeeded() {
    guard totalSeconds > 0 else { return }
    lastTickDate = Date()
    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      self?.handleAutoDismissTick()
    }
    RunLoop.main.add(timer, forMode: .common)
    dismissTimer = timer
  }

  private func handleAutoDismissTick() {
    guard !isCleanedUp, totalSeconds > 0 else { return }
    let now = Date()
    if isHovered || isDraggingFile {
      lastTickDate = now
      return
    }
    let dt: TimeInterval
    if let last = lastTickDate {
      dt = min(0.25, max(0.0, now.timeIntervalSince(last)))
    } else {
      dt = 0.05
    }
    lastTickDate = now
    remainingSeconds = max(0, remainingSeconds - dt)
    // Gene - Dec, 26, 2026: clamp auto-dismiss progress ratio to 1.0
    // let ratio = totalSeconds > 0 ? CGFloat(remainingSeconds / totalSeconds) : 0
    let ratio = totalSeconds > 0 ? CGFloat(min(1.0, remainingSeconds / totalSeconds)) : 0
    progressWidthConstraint?.constant = max(0, bounds.width * ratio)

    if remainingSeconds <= 0 {
      dismissTimer?.invalidate()
      dismissTimer = nil
      onAction?("dismissed")
    }
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = trackingArea {
      removeTrackingArea(existing)
      trackingArea = nil
    }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  override func mouseEntered(with event: NSEvent) {
    isHovered = true
    lastTickDate = Date()
    closeButton.isHidden = false
    NSAnimationContext.runAnimationGroup { ctx in
      ctx.duration = 0.12
      closeButton.animator().alphaValue = 1
    }
  }

  override func mouseExited(with event: NSEvent) {
    isHovered = false
    if totalSeconds > 0 {
      remainingSeconds = max(remainingSeconds, 2.0)
      let ratio = CGFloat(min(1.0, remainingSeconds / totalSeconds))
      progressWidthConstraint?.constant = max(0, bounds.width * ratio)
    }
    lastTickDate = Date()
    NSAnimationContext.runAnimationGroup({ ctx in
      ctx.duration = 0.12
      closeButton.animator().alphaValue = 0
    }, completionHandler: { [weak self] in
      guard let self = self, !self.isHovered, self.closeButton.alphaValue <= 0.01 else { return }
      self.closeButton.isHidden = true
    })
  }

  override func hitTest(_ point: NSPoint) -> NSView? {
    let hit = super.hitTest(point)
    guard let hitView = hit else { return nil }
    // Gene - Dec, 26, 2026: return button views instead of inner icon/label so acceptsFirstMouse runs on first click
    // if hitView === closeButton || hitView.isDescendant(of: closeButton) {
    //   return hitView
    // }
    // for button in actionButtons where hitView === button || hitView.isDescendant(of: button) {
    //   return hitView
    // }
    if hitView === closeButton || hitView.isDescendant(of: closeButton) {
      return closeButton
    }
    for button in actionButtons where hitView === button || hitView.isDescendant(of: button) {
      return button
    }
    if hitView === previewContainer || hitView.isDescendant(of: previewContainer) {
      return self
    }
    return hitView
  }

  override func mouseDown(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    let ptInPreview = previewContainer.convert(pt, from: self)
    if previewContainer.bounds.contains(ptInPreview) && !closeButton.frame.contains(ptInPreview) {
      mouseDownInPreview = true
      didStartDrag = false
      dragStartPoint = pt
      return
    }
    mouseDownInPreview = false
    super.mouseDown(with: event)
  }

  override func mouseDragged(with event: NSEvent) {
    guard mouseDownInPreview, !didStartDrag, let start = dragStartPoint else { return }
    let pt = convert(event.locationInWindow, from: nil)
    let distance = hypot(pt.x - start.x, pt.y - start.y)
    guard distance > 5.0 else { return }

    didStartDrag = true
    isDraggingFile = true
    lastTickDate = Date()

    let fileURL = URL(fileURLWithPath: imagePath) as NSURL
    let item = NSDraggingItem(pasteboardWriter: fileURL)
    let dragSize = NSSize(width: 160, height: 100)
    let dragPreview = NSImage(size: dragSize, flipped: false) { [weak self] _ in
      guard let self = self else { return false }
      let srcSize = self.image.size
      guard srcSize.width > 0 && srcSize.height > 0 else { return false }
      let scale = min(dragSize.width / srcSize.width, dragSize.height / srcSize.height)
      let drawW = srcSize.width * scale
      let drawH = srcSize.height * scale
      let drawRect = NSRect(
        x: (dragSize.width - drawW) / 2.0,
        y: (dragSize.height - drawH) / 2.0,
        width: drawW,
        height: drawH
      )
      self.image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 0.92)
      return true
    }
    let dragRect = NSRect(
      x: pt.x - dragSize.width / 2.0,
      y: pt.y - dragSize.height / 2.0,
      width: dragSize.width,
      height: dragSize.height
    )
    item.setDraggingFrame(dragRect, contents: dragPreview)
    beginDraggingSession(with: [item], event: event, source: self)
  }

  override func mouseUp(with event: NSEvent) {
    guard mouseDownInPreview else {
      super.mouseUp(with: event)
      return
    }
    let startedDrag = didStartDrag
    mouseDownInPreview = false
    didStartDrag = false
    dragStartPoint = nil

    if !startedDrag {
      let pt = convert(event.locationInWindow, from: nil)
      let ptInPreview = previewContainer.convert(pt, from: self)
      if previewContainer.bounds.contains(ptInPreview) && !closeButton.frame.contains(ptInPreview) {
        onAction?("edit")
      }
    }
  }

  func draggingSession(
    _ session: NSDraggingSession,
    sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    return context == .outsideApplication ? .copy : [.copy, .generic]
  }

  func draggingSession(
    _ session: NSDraggingSession,
    endedAt screenPoint: NSPoint,
    operation: NSDragOperation
  ) {
    // Gene - Dec, 26, 2026: clear drag tracking state when dragging session ends or cancels
    mouseDownInPreview = false
    didStartDrag = false
    dragStartPoint = nil
    isDraggingFile = false
    if operation != [] {
      onAction?("dismissed")
    } else {
      if totalSeconds > 0 {
        remainingSeconds = max(remainingSeconds, 2.0)
        let ratio = CGFloat(min(1.0, remainingSeconds / totalSeconds))
        progressWidthConstraint?.constant = max(0, bounds.width * ratio)
      }
      lastTickDate = Date()
    }
  }
}

// MARK: - Phase 3A Video Studio Exporter

// Gene - Dec, 26, 2026: add VideoStudioExporter for hardware-accelerated MP4 and GIF studio compositing
private struct StudioZoomSegment {
  let id: String
  let startMs: Int
  let endMs: Int
  let focusX: Double
  let focusY: Double
  let zoomScale: Double
  let isAutoGenerated: Bool

  var durationMs: Int {
    max(0, endMs - startMs)
  }

  static func parse(_ map: [String: Any]) -> StudioZoomSegment? {
    guard
      let rawStart = (map["startMs"] as? NSNumber)?.intValue,
      let rawEnd = (map["endMs"] as? NSNumber)?.intValue,
      let rawFocusX = (map["focusX"] as? NSNumber)?.doubleValue,
      let rawFocusY = (map["focusY"] as? NSNumber)?.doubleValue,
      rawFocusX.isFinite,
      rawFocusY.isFinite
    else {
      return nil
    }
    let rawScale = (map["zoomScale"] as? NSNumber)?.doubleValue ?? 1.75
    let zoomScale = rawScale.isFinite ? min(2.5, max(1.0, rawScale)) : 1.75
    let id = (map["id"] as? String) ?? ""
    let isAuto = (map["isAutoGenerated"] as? Bool) ?? false
    let startMs = max(0, rawStart)
    let endMs = max(startMs, rawEnd)
    return StudioZoomSegment(
      id: id,
      startMs: startMs,
      endMs: endMs,
      focusX: min(1.0, max(0.0, rawFocusX)),
      focusY: min(1.0, max(0.0, rawFocusY)),
      zoomScale: zoomScale,
      isAutoGenerated: isAuto
    )
  }
}

private struct StudioClickEvent {
  let timestampMs: Int
  let x: Double
  let y: Double
  let button: String

  static func parse(_ map: [String: Any]) -> StudioClickEvent? {
    guard
      let rawTs = (map["timestampMs"] as? NSNumber)?.intValue,
      let rawX = (map["x"] as? NSNumber)?.doubleValue,
      let rawY = (map["y"] as? NSNumber)?.doubleValue,
      rawTs >= 0,
      rawX.isFinite,
      rawY.isFinite
    else {
      return nil
    }
    let button = ((map["button"] as? String) == "right") ? "right" : "left"
    return StudioClickEvent(
      timestampMs: rawTs,
      x: min(1.0, max(0.0, rawX)),
      y: min(1.0, max(0.0, rawY)),
      button: button
    )
  }
}

private struct StudioKeystrokeEvent {
  let timestampMs: Int
  let keys: [String]
  let displayLabel: String

  static func parse(_ map: [String: Any]) -> StudioKeystrokeEvent? {
    guard
      let rawTs = (map["timestampMs"] as? NSNumber)?.intValue,
      rawTs >= 0
    else {
      return nil
    }
    let rawDisplay = (map["displayLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    var parsedKeys: [String] = []
    if let rawKeys = map["keys"] as? [Any] {
      for item in rawKeys {
        if let str = item as? String {
          let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty {
            parsedKeys.append(trimmed)
          }
        }
      }
    }
    if parsedKeys.isEmpty && !rawDisplay.isEmpty {
      parsedKeys.append(rawDisplay)
    }
    guard !parsedKeys.isEmpty else { return nil }
    let label = rawDisplay.isEmpty ? parsedKeys.joined() : rawDisplay
    return StudioKeystrokeEvent(timestampMs: rawTs, keys: parsedKeys, displayLabel: label)
  }
}

// Gene - Dec, 26, 2026: parse webcam overlay layout config for studio MP4/GIF export
private struct StudioWebcamConfig {
  let enabled: Bool
  let shape: String
  let corner: String
  let sizeRatio: Double
  let mirrored: Bool
  let showBorder: Bool
  let shrinkDuringZoom: Bool
  let marginRatio: Double

  static func parse(_ map: [String: Any]?) -> StudioWebcamConfig? {
    guard let map = map else { return nil }
    let enabled = (map["enabled"] as? Bool) ?? true
    let rawShape = map["shape"] as? String
    let shape: String
    if rawShape == "roundedRect" || rawShape == "square" {
      shape = rawShape!
    } else {
      shape = "circle"
    }
    let rawCorner = map["corner"] as? String
    let corner: String
    if rawCorner == "bottomRight" || rawCorner == "topLeft" || rawCorner == "topRight" {
      corner = rawCorner!
    } else {
      corner = "bottomLeft"
    }
    let rawSize = (map["sizeRatio"] as? NSNumber)?.doubleValue ?? 0.22
    let sizeRatio = rawSize.isFinite ? min(0.34, max(0.12, rawSize)) : 0.22
    let mirrored = (map["mirrored"] as? Bool) ?? true
    let showBorder = (map["showBorder"] as? Bool) ?? true
    let shrinkDuringZoom = (map["shrinkDuringZoom"] as? Bool) ?? true
    let rawMargin = (map["marginRatio"] as? NSNumber)?.doubleValue ?? 0.04
    let marginRatio = rawMargin.isFinite ? min(0.12, max(0.0, rawMargin)) : 0.04
    return StudioWebcamConfig(
      enabled: enabled,
      shape: shape,
      corner: corner,
      sizeRatio: sizeRatio,
      mirrored: mirrored,
      showBorder: showBorder,
      shrinkDuringZoom: shrinkDuringZoom,
      marginRatio: marginRatio
    )
  }
}

private struct StudioExportRecipe {
  let videoPath: String
  let targetPath: String
  let startMs: Int
  let endMs: Int
  let outputWidth: Int
  let outputHeight: Int
  let videoRect: CGRect
  let cornerRadius: CGFloat
  let backdropPngData: Data?
  let zoomEnabled: Bool
  let zoomSegments: [StudioZoomSegment]
  let clickEvents: [StudioClickEvent]
  let keystrokesEnabled: Bool
  let keystrokePosition: String
  let keystrokeEvents: [StudioKeystrokeEvent]
  // Gene - Dec, 26, 2026: add optional webcam companion path and overlay config
  let webcamPath: String?
  let webcamConfig: StudioWebcamConfig?
  let isDark: Bool
  let fps: Int
  let maxWidth: Int

  static func parse(_ args: [String: Any]) -> StudioExportRecipe? {
    guard
      let videoPath = args["videoPath"] as? String, !videoPath.isEmpty,
      let targetPath = args["targetPath"] as? String, !targetPath.isEmpty
    else {
      return nil
    }

    let rawWidth = (args["outputWidth"] as? NSNumber)?.intValue ?? 0
    let rawHeight = (args["outputHeight"] as? NSNumber)?.intValue ?? 0
    guard rawWidth >= 16, rawHeight >= 16 else {
      return nil
    }

    let startMs = max(0, (args["startMs"] as? NSNumber)?.intValue ?? 0)
    let endMs = max(0, (args["endMs"] as? NSNumber)?.intValue ?? 0)

    var vRect = CGRect(x: 0, y: 0, width: rawWidth, height: rawHeight)
    var cornerRadius: CGFloat = 0
    if let rectMap = args["videoRect"] as? [String: Any] {
      let rx = CGFloat((rectMap["x"] as? NSNumber)?.doubleValue ?? 0.0)
      let ry = CGFloat((rectMap["y"] as? NSNumber)?.doubleValue ?? 0.0)
      let rw = CGFloat((rectMap["width"] as? NSNumber)?.doubleValue ?? Double(rawWidth))
      let rh = CGFloat((rectMap["height"] as? NSNumber)?.doubleValue ?? Double(rawHeight))
      if rw > 0 && rh > 0 {
        vRect = CGRect(x: rx, y: ry, width: rw, height: rh)
      }
      cornerRadius = max(0, CGFloat((rectMap["cornerRadius"] as? NSNumber)?.doubleValue ?? 0.0))
    }

    let backdropData = (args["backdropPngBytes"] as? FlutterStandardTypedData)?.data
    let zoomEnabled = (args["zoomEnabled"] as? Bool) ?? false

    var zoomSegments: [StudioZoomSegment] = []
    if let rawSegments = args["zoomSegments"] as? [[String: Any]] {
      zoomSegments = rawSegments.compactMap(StudioZoomSegment.parse).sorted { $0.startMs < $1.startMs }
    }

    var clickEvents: [StudioClickEvent] = []
    if let rawClicks = args["clickEvents"] as? [[String: Any]] {
      clickEvents = rawClicks.compactMap(StudioClickEvent.parse).sorted { $0.timestampMs < $1.timestampMs }
    }

    let keystrokesEnabled = (args["keystrokesEnabled"] as? Bool) ?? false
    let keystrokePosition = (args["keystrokePosition"] as? String) ?? "bottomCenter"
    var keystrokeEvents: [StudioKeystrokeEvent] = []
    if let rawKeys = args["keystrokeEvents"] as? [[String: Any]] {
      keystrokeEvents = rawKeys.compactMap(StudioKeystrokeEvent.parse).sorted { $0.timestampMs < $1.timestampMs }
    }

    let isDark = (args["isDark"] as? Bool) ?? false
    let fps = max(1, min(30, (args["fps"] as? NSNumber)?.intValue ?? 15))
    let maxWidth = max(0, (args["maxWidth"] as? NSNumber)?.intValue ?? 0)
    // Gene - Dec, 26, 2026: parse optional webcamPath and webcamConfig for studio compositing
    let rawWebcamPath = (args["webcamPath"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
    let webcamPath: String?
    if let cam = rawWebcamPath, !cam.isEmpty, FileManager.default.fileExists(atPath: cam) {
      webcamPath = cam
    } else {
      webcamPath = nil
    }
    let webcamConfig = StudioWebcamConfig.parse(args["webcamConfig"] as? [String: Any])

    // Gene - Dec, 26, 2026: include webcamPath and webcamConfig in parsed export recipe
    // return StudioExportRecipe(
    //   videoPath: videoPath,
    //   targetPath: targetPath,
    //   startMs: startMs,
    //   endMs: endMs,
    //   outputWidth: rawWidth,
    //   outputHeight: rawHeight,
    //   videoRect: vRect,
    //   cornerRadius: cornerRadius,
    //   backdropPngData: backdropData,
    //   zoomEnabled: zoomEnabled,
    //   zoomSegments: zoomSegments,
    //   clickEvents: clickEvents,
    //   keystrokesEnabled: keystrokesEnabled,
    //   keystrokePosition: keystrokePosition,
    //   keystrokeEvents: keystrokeEvents,
    //   isDark: isDark,
    //   fps: fps,
    //   maxWidth: maxWidth
    // )
    return StudioExportRecipe(
      videoPath: videoPath,
      targetPath: targetPath,
      startMs: startMs,
      endMs: endMs,
      outputWidth: rawWidth,
      outputHeight: rawHeight,
      videoRect: vRect,
      cornerRadius: cornerRadius,
      backdropPngData: backdropData,
      zoomEnabled: zoomEnabled,
      zoomSegments: zoomSegments,
      clickEvents: clickEvents,
      keystrokesEnabled: keystrokesEnabled,
      keystrokePosition: keystrokePosition,
      keystrokeEvents: keystrokeEvents,
      webcamPath: webcamPath,
      webcamConfig: webcamConfig,
      isDark: isDark,
      fps: fps,
      maxWidth: maxWidth
    )
  }
}

private final class VideoStudioExporter: @unchecked Sendable {
  private static let easeInMs: Double = 380.0
  private static let easeOutMs: Double = 460.0
  private static let panDurationMs: Double = 300.0
  private static let keystrokeHoldMs: Int = 1200
  private static let keystrokeFadeInMs: Int = 120
  private static let keystrokeFadeOutMs: Int = 220

  private let recipe: StudioExportRecipe
  private let onProgress: (Double) -> Void
  private let workQueue = DispatchQueue(label: "com.snipsnap.studioexporter.work", qos: .userInitiated)
  private let stateLock = NSLock()
  private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
  private lazy var backdropCGImage: CGImage? = Self.decodePngCGImage(recipe.backdropPngData)

  private var _isCancelled: Bool = false
  private var didComplete: Bool = false
  private var activeReader: AVAssetReader?
  // Gene - Dec, 26, 2026: track companion webcam reader so cancel and completion release it
  private var activeWebcamReader: AVAssetReader?
  private var activeWriter: AVAssetWriter?
  private var activeCancelHook: (() -> Void)?
  private var lastProgressReported: Double = -1.0
  private var lastProgressReportNs: UInt64 = 0

  init(recipe: StudioExportRecipe, onProgress: @escaping (Double) -> Void) {
    self.recipe = recipe
    self.onProgress = onProgress
  }

  var isCancelled: Bool {
    stateLock.lock()
    let val = _isCancelled
    stateLock.unlock()
    return val
  }

  func cancel() {
    stateLock.lock()
    if _isCancelled {
      stateLock.unlock()
      return
    }
    _isCancelled = true
    let reader = activeReader
    let webcamReader = activeWebcamReader
    let writer = activeWriter
    let hook = activeCancelHook
    stateLock.unlock()

    reader?.cancelReading()
    webcamReader?.cancelReading()
    writer?.cancelWriting()
    hook?()
  }

  func exportVideo(completion: @escaping @Sendable (String?) -> Void) {
    let inputURL = URL(fileURLWithPath: recipe.videoPath)
    let outputURL = URL(fileURLWithPath: recipe.targetPath)
    let asset = AVURLAsset(url: inputURL)

    Task { [self] in
      do {
        let loadedDuration = try await asset.load(.duration)
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let videoTrack = videoTracks.first else {
          self.finishOnce(with: nil, cleanupPartial: false, completion: completion)
          return
        }
        let videoTransform = (try? await videoTrack.load(.preferredTransform)) ?? .identity
        let audioTracks = (try? await asset.loadTracks(withMediaType: .audio)) ?? []
        let audioTrack = audioTracks.first

        // Gene - Dec, 26, 2026: load optional companion webcam track when webcam compositing is enabled
        var webcamAsset: AVURLAsset? = nil
        var webcamTrack: AVAssetTrack? = nil
        var webcamTransform: CGAffineTransform = .identity
        if let camPath = self.recipe.webcamPath,
           let camCfg = self.recipe.webcamConfig,
           camCfg.enabled
        {
          let candidateAsset = AVURLAsset(url: URL(fileURLWithPath: camPath))
          if let camTracks = try? await candidateAsset.loadTracks(withMediaType: .video),
             let camTrack = camTracks.first
          {
            webcamAsset = candidateAsset
            webcamTrack = camTrack
            webcamTransform = (try? await camTrack.load(.preferredTransform)) ?? .identity
          }
        }

        // Gene - Dec, 26, 2026: box AVAssetTrack references before dispatching onto workQueue
        let videoTrackBox = UncheckedSendableBox(value: videoTrack)
        let audioTrackBox = UncheckedSendableBox(value: audioTrack)
        let webcamTrackBox = UncheckedSendableBox(value: webcamTrack)
        self.workQueue.async { [self] in
          self.runVideoExportPipeline(
            asset: asset,
            loadedDuration: loadedDuration,
            videoTrack: videoTrackBox.value,
            videoTransform: videoTransform,
            audioTrack: audioTrackBox.value,
            webcamAsset: webcamAsset,
            webcamTrack: webcamTrackBox.value,
            webcamTransform: webcamTransform,
            outputURL: outputURL,
            completion: completion
          )
        }
      } catch {
        self.finishOnce(with: nil, cleanupPartial: false, completion: completion)
      }
    }
  }

  func exportGif(completion: @escaping @Sendable (String?) -> Void) {
    let inputURL = URL(fileURLWithPath: recipe.videoPath)
    let outputURL = URL(fileURLWithPath: recipe.targetPath)
    let asset = AVURLAsset(url: inputURL)

    Task { [self] in
      do {
        let loadedDuration = try await asset.load(.duration)
        self.workQueue.async { [self] in
          self.runGifExportPipeline(
            asset: asset,
            loadedDuration: loadedDuration,
            outputURL: outputURL,
            completion: completion
          )
        }
      } catch {
        self.finishOnce(with: nil, cleanupPartial: false, completion: completion)
      }
    }
  }

  private func finishOnce(
    with path: String?,
    cleanupPartial: Bool,
    completion: @escaping @Sendable (String?) -> Void
  ) {
    stateLock.lock()
    if didComplete {
      stateLock.unlock()
      return
    }
    didComplete = true
    activeReader = nil
    activeWebcamReader = nil
    activeWriter = nil
    activeCancelHook = nil
    stateLock.unlock()

    if cleanupPartial || path == nil {
      try? FileManager.default.removeItem(atPath: recipe.targetPath)
    }
    completion(path)
  }

  private func emitProgress(_ rawProgress: Double, force: Bool = false) {
    let progress = min(1.0, max(0.0, rawProgress))
    let nowNs = DispatchTime.now().uptimeNanoseconds
    if !force {
      let delta = progress - lastProgressReported
      let elapsedNs = nowNs >= lastProgressReportNs ? (nowNs - lastProgressReportNs) : 0
      if delta < 0.02 && elapsedNs < 100_000_000 {
        return
      }
    }
    lastProgressReported = progress
    lastProgressReportNs = nowNs
    let cb = onProgress
    DispatchQueue.main.async {
      cb(progress)
    }
  }

  // MARK: MP4 Pipeline

  // Gene - Dec, 26, 2026: add dual-reader companion webcam decoding to MP4 export pipeline
  // private func runVideoExportPipeline(
  //   asset: AVURLAsset,
  //   loadedDuration: CMTime,
  //   videoTrack: AVAssetTrack,
  //   videoTransform: CGAffineTransform,
  //   audioTrack: AVAssetTrack?,
  //   outputURL: URL,
  //   completion: @escaping @Sendable (String?) -> Void
  // ) {
  private func runVideoExportPipeline(
    asset: AVURLAsset,
    loadedDuration: CMTime,
    videoTrack: AVAssetTrack,
    videoTransform: CGAffineTransform,
    audioTrack: AVAssetTrack?,
    webcamAsset: AVURLAsset?,
    webcamTrack: AVAssetTrack?,
    webcamTransform: CGAffineTransform,
    outputURL: URL,
    completion: @escaping @Sendable (String?) -> Void
  ) {
    guard !isCancelled else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: outputURL)

    let totalDurationMs = max(0, Int((CMTimeGetSeconds(loadedDuration) * 1000.0).rounded()))
    let effectiveStartMs = max(0, recipe.startMs)
    let effectiveEndMs = min(totalDurationMs, recipe.endMs > effectiveStartMs ? recipe.endMs : totalDurationMs)
    let spanMs = max(1, effectiveEndMs - effectiveStartMs)
    guard effectiveEndMs > effectiveStartMs else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    let startTime = CMTime(value: Int64(effectiveStartMs), timescale: 1000)
    let endTime = CMTime(value: Int64(effectiveEndMs), timescale: 1000)
    let timeRange = CMTimeRangeFromTimeToTime(start: startTime, end: endTime)

    guard let reader = try? AVAssetReader(asset: asset) else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }
    reader.timeRange = timeRange

    let videoReaderSettings: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA)
    ]
    let videoReaderOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: videoReaderSettings)
    videoReaderOutput.alwaysCopiesSampleData = false
    guard reader.canAdd(videoReaderOutput) else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }
    reader.add(videoReaderOutput)

    var audioReaderOutput: AVAssetReaderTrackOutput?
    if let srcAudio = audioTrack {
      let audioReaderSettings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatLinearPCM),
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
        AVSampleRateKey: 48_000,
        AVNumberOfChannelsKey: 2,
      ]
      let candidateOutput = AVAssetReaderTrackOutput(track: srcAudio, outputSettings: audioReaderSettings)
      candidateOutput.alwaysCopiesSampleData = false
      if reader.canAdd(candidateOutput) {
        reader.add(candidateOutput)
        audioReaderOutput = candidateOutput
      }
    }

    guard let writer = try? AVAssetWriter(outputURL: outputURL, fileType: .mp4) else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    let outW = max(16, recipe.outputWidth & ~1)
    let outH = max(16, recipe.outputHeight & ~1)
    let bitrate = max(4_000_000, outW * outH * 6)
    let videoWriterSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: outW,
      AVVideoHeightKey: outH,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: bitrate,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
      ],
    ]
    let videoWriterInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoWriterSettings)
    videoWriterInput.expectsMediaDataInRealTime = false

    let adaptorAttrs: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: outW,
      kCVPixelBufferHeightKey as String: outH,
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: videoWriterInput,
      sourcePixelBufferAttributes: adaptorAttrs
    )
    guard writer.canAdd(videoWriterInput) else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }
    writer.add(videoWriterInput)

    var audioWriterInput: AVAssetWriterInput?
    if audioReaderOutput != nil {
      let audioWriterSettings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
        AVNumberOfChannelsKey: 2,
        AVSampleRateKey: 48_000,
        AVEncoderBitRateKey: 192_000,
      ]
      let candidateAudioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioWriterSettings)
      candidateAudioInput.expectsMediaDataInRealTime = false
      if writer.canAdd(candidateAudioInput) {
        writer.add(candidateAudioInput)
        audioWriterInput = candidateAudioInput
      }
    }

    guard writer.startWriting() else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }
    writer.startSession(atSourceTime: .zero)

    guard reader.startReading() else {
      writer.cancelWriting()
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    // Gene - Dec, 26, 2026: open companion webcam reader over the same clip range when enabled
    var webcamReader: AVAssetReader? = nil
    var webcamReaderOutput: AVAssetReaderTrackOutput? = nil
    if let camAsset = webcamAsset,
       let camTrack = webcamTrack,
       let candidateCamReader = try? AVAssetReader(asset: camAsset)
    {
      candidateCamReader.timeRange = timeRange
      let camOutput = AVAssetReaderTrackOutput(track: camTrack, outputSettings: videoReaderSettings)
      camOutput.alwaysCopiesSampleData = false
      if candidateCamReader.canAdd(camOutput) {
        candidateCamReader.add(camOutput)
        if candidateCamReader.startReading() {
          webcamReader = candidateCamReader
          webcamReaderOutput = camOutput
        } else {
          candidateCamReader.cancelReading()
        }
      }
    }

    let group = DispatchGroup()
    var videoDone = false
    var audioDone = (audioWriterInput == nil || audioReaderOutput == nil)
    var didLeaveVideo = false
    var didLeaveAudio = audioDone
    var lastWrittenVideoPts = CMTime(value: -1, timescale: 1000)
    var wroteVideoFrames = 0
    var failedWrite = false

    let leaveVideoIfNeeded = {
      if !didLeaveVideo {
        didLeaveVideo = true
        group.leave()
      }
    }
    let leaveAudioIfNeeded = {
      if !didLeaveAudio {
        didLeaveAudio = true
        group.leave()
      }
    }

    stateLock.lock()
    activeReader = reader
    activeWebcamReader = webcamReader
    activeWriter = writer
    activeCancelHook = { [weak self] in
      self?.workQueue.async {
        videoDone = true
        audioDone = true
        leaveVideoIfNeeded()
        leaveAudioIfNeeded()
      }
    }
    stateLock.unlock()

    if isCancelled {
      reader.cancelReading()
      webcamReader?.cancelReading()
      writer.cancelWriting()
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    emitProgress(0.0, force: true)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    let orientation = Self.cgOrientation(from: videoTransform)
    let webcamOrientation = Self.cgOrientation(from: webcamTransform)

    group.enter()
    let videoInputBox = UncheckedSendableBox(value: videoWriterInput)
    let videoOutputBox = UncheckedSendableBox(value: videoReaderOutput)
    let adaptorBox = UncheckedSendableBox(value: adaptor)
    let readerBox = UncheckedSendableBox(value: reader)
    let webcamReaderBox = UncheckedSendableBox(value: webcamReader)
    let webcamOutputBox = UncheckedSendableBox(value: webcamReaderOutput)
    // Gene - Dec, 26, 2026: keep writerBox in scope so video write loop aborts on writer failure too
    let writerBox = UncheckedSendableBox(value: writer)

    var currentWebcamCGImage: CGImage?
    var pendingWebcamCGImage: CGImage?
    var pendingWebcamPtsMs: Int?
    var webcamReaderExhausted = (webcamReaderOutput == nil)

    videoWriterInput.requestMediaDataWhenReady(on: workQueue) { [weak self] in
      guard let self = self else {
        leaveVideoIfNeeded()
        return
      }
      let vInput = videoInputBox.value
      let vOut = videoOutputBox.value
      let pbAdaptor = adaptorBox.value
      let camOut = webcamOutputBox.value

      let pullNextWebcamFrame: () -> Void = {
        guard let camOut = camOut, !webcamReaderExhausted else {
          webcamReaderExhausted = true
          return
        }
        autoreleasepool {
          if let camSample = camOut.copyNextSampleBuffer(),
             let camBuf = CMSampleBufferGetImageBuffer(camSample),
             let camImg = self.makeCGImage(from: camBuf, orientation: webcamOrientation)
          {
            let camPts = CMSampleBufferGetPresentationTimeStamp(camSample)
            pendingWebcamCGImage = camImg
            pendingWebcamPtsMs = Int((CMTimeGetSeconds(camPts) * 1000.0).rounded())
          } else {
            pendingWebcamCGImage = nil
            pendingWebcamPtsMs = nil
            webcamReaderExhausted = true
          }
        }
      }

      while vInput.isReadyForMoreMediaData && !videoDone {
        if self.isCancelled || failedWrite {
          videoDone = true
          vInput.markAsFinished()
          leaveVideoIfNeeded()
          break
        }

        guard let sampleBuffer = vOut.copyNextSampleBuffer() else {
          videoDone = true
          vInput.markAsFinished()
          leaveVideoIfNeeded()
          break
        }

        let rawPts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let sourceMs = max(effectiveStartMs, Int((CMTimeGetSeconds(rawPts) * 1000.0).rounded()))
        var outPts = CMTimeSubtract(rawPts, startTime)
        if outPts < .zero {
          outPts = .zero
        }
        if outPts <= lastWrittenVideoPts {
          outPts = CMTimeAdd(lastWrittenVideoPts, CMTime(value: 1, timescale: 1000))
        }

        // Advance companion webcam reader to match sourceMs, holding the previous decoded CGImage across gaps.
        if !webcamReaderExhausted {
          if pendingWebcamPtsMs == nil {
            pullNextWebcamFrame()
          }
          while let nextPtsMs = pendingWebcamPtsMs, nextPtsMs <= sourceMs {
            currentWebcamCGImage = pendingWebcamCGImage
            pendingWebcamCGImage = nil
            pendingWebcamPtsMs = nil
            pullNextWebcamFrame()
          }
        }
        let activeWebcamImg: CGImage?
        if let cur = currentWebcamCGImage {
          activeWebcamImg = cur
        } else if let pending = pendingWebcamCGImage,
                  let nextPtsMs = pendingWebcamPtsMs,
                  (nextPtsMs - sourceMs) <= 500
        {
          activeWebcamImg = pending
        } else {
          activeWebcamImg = nil
        }

        var appended = false
        autoreleasepool {
          if let srcBuffer = CMSampleBufferGetImageBuffer(sampleBuffer),
             let srcCGImage = self.makeCGImage(from: srcBuffer, orientation: orientation),
             let outBuffer = self.allocatePixelBuffer(pool: pbAdaptor.pixelBufferPool, width: outW, height: outH)
          {
            CVPixelBufferLockBaseAddress(outBuffer, [])
            var createdCtx: CGContext?
            if let baseAddr = CVPixelBufferGetBaseAddress(outBuffer) {
              createdCtx = CGContext(
                data: baseAddr,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(outBuffer),
                space: colorSpace,
                bitmapInfo: bitmapInfo
              )
            }
            if let ctx = createdCtx {
              self.compositeFrame(
                sourceImage: srcCGImage,
                sourceMs: sourceMs,
                into: ctx,
                width: outW,
                height: outH,
                videoRect: self.recipe.videoRect,
                cornerRadius: self.recipe.cornerRadius,
                webcamImage: activeWebcamImg
              )
              CVPixelBufferUnlockBaseAddress(outBuffer, [])
              appended = pbAdaptor.append(outBuffer, withPresentationTime: outPts)
            } else {
              CVPixelBufferUnlockBaseAddress(outBuffer, [])
            }
          }
        }

        if appended {
          lastWrittenVideoPts = outPts
          wroteVideoFrames += 1
          let progress = Double(sourceMs - effectiveStartMs) / Double(spanMs)
          self.emitProgress(progress * 0.96)
        // Gene - Dec, 26, 2026: abort immediately when either reader or writer fails mid-export
        // } else if readerBox.value.status == .failed {
        } else if readerBox.value.status == .failed || writerBox.value.status == .failed {
          failedWrite = true
          videoDone = true
          vInput.markAsFinished()
          leaveVideoIfNeeded()
          break
        }
      }
    }

    if let aInput = audioWriterInput, let aOut = audioReaderOutput {
      group.enter()
      let aInputBox = UncheckedSendableBox(value: aInput)
      let aOutputBox = UncheckedSendableBox(value: aOut)
      var lastAudioEndPts = CMTime.zero

      aInput.requestMediaDataWhenReady(on: workQueue) { [weak self] in
        guard let self = self else {
          leaveAudioIfNeeded()
          return
        }
        let audioIn = aInputBox.value
        let audioOut = aOutputBox.value

        while audioIn.isReadyForMoreMediaData && !audioDone {
          if self.isCancelled || failedWrite {
            audioDone = true
            audioIn.markAsFinished()
            leaveAudioIfNeeded()
            break
          }

          guard let sampleBuffer = audioOut.copyNextSampleBuffer() else {
            audioDone = true
            audioIn.markAsFinished()
            leaveAudioIfNeeded()
            break
          }

          let rawPts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
          if CMTimeCompare(rawPts, startTime) < 0 {
            continue
          }

          if let rebased = Self.rebaseAudioSampleBuffer(sampleBuffer, subtracting: startTime, minPts: lastAudioEndPts) {
            let rebasedPts = CMSampleBufferGetPresentationTimeStamp(rebased)
            let rebasedDur = CMSampleBufferGetDuration(rebased)
            if rebasedPts >= .zero {
              if audioIn.append(rebased) {
                if rebasedDur.isValid && rebasedDur > .zero {
                  lastAudioEndPts = CMTimeAdd(rebasedPts, rebasedDur)
                } else {
                  lastAudioEndPts = rebasedPts
                }
              }
            }
          }
        }
      }
    }

    // Gene - Dec, 26, 2026: remove duplicate writerBox declaration now moved above video loop
    // let writerBox = UncheckedSendableBox(value: writer)
    // Gene - Dec, 26, 2026: release companion webcam reader on all export exit paths
    group.notify(queue: workQueue) { [self] in
      if self.isCancelled || failedWrite || readerBox.value.status == .failed || wroteVideoFrames == 0 {
        readerBox.value.cancelReading()
        webcamReaderBox.value?.cancelReading()
        writerBox.value.cancelWriting()
        self.finishOnce(with: nil, cleanupPartial: true, completion: completion)
        return
      }

      webcamReaderBox.value?.cancelReading()
      writerBox.value.finishWriting { [self] in
        let finishedWriter = writerBox.value
        let attrs = try? FileManager.default.attributesOfItem(atPath: self.recipe.targetPath)
        let fileSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        let ok = !self.isCancelled && finishedWriter.status == .completed && fileSize > 0
        if ok {
          self.emitProgress(1.0, force: true)
          self.finishOnce(with: self.recipe.targetPath, cleanupPartial: false, completion: completion)
        } else {
          self.finishOnce(with: nil, cleanupPartial: true, completion: completion)
        }
      }
    }
  }

  // MARK: GIF Pipeline

  private func runGifExportPipeline(
    asset: AVURLAsset,
    loadedDuration: CMTime,
    outputURL: URL,
    completion: @escaping @Sendable (String?) -> Void
  ) {
    guard !isCancelled else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? FileManager.default.removeItem(at: outputURL)

    let totalDurationMs = max(0, Int((CMTimeGetSeconds(loadedDuration) * 1000.0).rounded()))
    let effectiveStartMs = max(0, recipe.startMs)
    let effectiveEndMs = min(totalDurationMs, recipe.endMs > effectiveStartMs ? recipe.endMs : totalDurationMs)
    let spanMs = max(100, effectiveEndMs - effectiveStartMs)

    let clampedFps = max(1, min(30, recipe.fps))
    let stepMs = max(33, 1000 / clampedFps)
    let frameCount = min(900, max(1, (spanMs / stepMs) + 1))

    let gifScale: CGFloat
    if recipe.maxWidth > 0 && recipe.outputWidth > recipe.maxWidth {
      gifScale = CGFloat(recipe.maxWidth) / CGFloat(recipe.outputWidth)
    } else {
      gifScale = 1.0
    }

    let outW = max(16, Int((CGFloat(recipe.outputWidth) * gifScale).rounded()))
    let outH = max(16, Int((CGFloat(recipe.outputHeight) * gifScale).rounded()))
    let scaledVideoRect = CGRect(
      x: recipe.videoRect.origin.x * gifScale,
      y: recipe.videoRect.origin.y * gifScale,
      width: recipe.videoRect.size.width * gifScale,
      height: recipe.videoRect.size.height * gifScale
    )
    let scaledCornerRadius = recipe.cornerRadius * gifScale

    guard let dest = CGImageDestinationCreateWithURL(
      outputURL as CFURL,
      UTType.gif.identifier as CFString,
      frameCount,
      nil
    ) else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    let fileProps: [String: Any] = [
      kCGImagePropertyGIFDictionary as String: [
        kCGImagePropertyGIFLoopCount as String: 0
      ]
    ]
    CGImageDestinationSetProperties(dest, fileProps as CFDictionary)

    let delaySeconds = Double(stepMs) / 1000.0
    let frameProps: [String: Any] = [
      kCGImagePropertyGIFDictionary as String: [
        kCGImagePropertyGIFDelayTime as String: delaySeconds,
        kCGImagePropertyGIFUnclampedDelayTime as String: delaySeconds,
      ]
    ]

    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero

    // Gene - Dec, 26, 2026: open companion webcam image generator for GIF compositing when enabled
    var camGenerator: AVAssetImageGenerator? = nil
    if let camPath = recipe.webcamPath,
       let camCfg = recipe.webcamConfig,
       camCfg.enabled
    {
      let camAsset = AVURLAsset(url: URL(fileURLWithPath: camPath))
      let gen = AVAssetImageGenerator(asset: camAsset)
      gen.appliesPreferredTrackTransform = true
      gen.requestedTimeToleranceBefore = .zero
      gen.requestedTimeToleranceAfter = .zero
      camGenerator = gen
    }

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
    guard let ctx = CGContext(
      data: nil,
      width: outW,
      height: outH,
      bitsPerComponent: 8,
      bytesPerRow: outW * 4,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    ) else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    emitProgress(0.0, force: true)
    var added = 0
    var lastWebcamImg: CGImage?
    for idx in 0..<frameCount {
      if isCancelled {
        finishOnce(with: nil, cleanupPartial: true, completion: completion)
        return
      }
      let tsMs = min(effectiveEndMs, effectiveStartMs + idx * stepMs)
      let cm = CMTime(value: Int64(tsMs), timescale: 1000)

      autoreleasepool {
        if let camGen = camGenerator,
           let camImg = try? camGen.copyCGImage(at: cm, actualTime: nil)
        {
          lastWebcamImg = camImg
        }
        if let srcImg = try? generator.copyCGImage(at: cm, actualTime: nil), !self.isCancelled {
          ctx.clear(CGRect(x: 0, y: 0, width: outW, height: outH))
          self.compositeFrame(
            sourceImage: srcImg,
            sourceMs: tsMs,
            into: ctx,
            width: outW,
            height: outH,
            videoRect: scaledVideoRect,
            cornerRadius: scaledCornerRadius,
            webcamImage: lastWebcamImg
          )
          if let outImg = ctx.makeImage() {
            CGImageDestinationAddImage(dest, outImg, frameProps as CFDictionary)
            added += 1
          }
        }
      }

      let progress = Double(idx + 1) / Double(frameCount)
      emitProgress(progress * 0.94)
    }

    if isCancelled || added == 0 {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
      return
    }

    let finalized = CGImageDestinationFinalize(dest)
    let attrs = try? FileManager.default.attributesOfItem(atPath: recipe.targetPath)
    let fileSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0
    if finalized && fileSize > 0 && !isCancelled {
      emitProgress(1.0, force: true)
      finishOnce(with: recipe.targetPath, cleanupPartial: false, completion: completion)
    } else {
      finishOnce(with: nil, cleanupPartial: true, completion: completion)
    }
  }

  // MARK: Compositor & Camera Math

  // Gene - Dec, 26, 2026: composite optional webcam pip bubble between screen video and keystroke badges
  // private func compositeFrame(
  //   sourceImage: CGImage,
  //   sourceMs: Int,
  //   into ctx: CGContext,
  //   width: Int,
  //   height: Int,
  //   videoRect: CGRect,
  //   cornerRadius: CGFloat
  // ) {
  private func compositeFrame(
    sourceImage: CGImage,
    sourceMs: Int,
    into ctx: CGContext,
    width: Int,
    height: Int,
    videoRect: CGRect,
    cornerRadius: CGFloat,
    webcamImage: CGImage? = nil
  ) {
    let w = CGFloat(width)
    let h = CGFloat(height)
    let fullRect = CGRect(x: 0, y: 0, width: w, height: h)

    // Gene - Dec, 26, 2026: clear recycled pixel buffers before drawing so transparent backdrops never ghost
    ctx.clear(fullRect)
    if let bg = backdropCGImage {
      ctx.interpolationQuality = .high
      ctx.draw(bg, in: fullRect)
    } else {
      ctx.setFillColor(CGColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1.0))
      ctx.fill(fullRect)
    }

    // Dart videoRect uses top-left origin; CoreGraphics bitmap context uses bottom-left origin.
    let cgVideoRect = CGRect(
      x: videoRect.origin.x,
      y: h - videoRect.origin.y - videoRect.size.height,
      width: videoRect.size.width,
      height: videoRect.size.height
    )
    let clippedRadius = min(cornerRadius, min(cgVideoRect.width, cgVideoRect.height) / 2.0)

    let (zoomScale, cropNorm) = evaluateZoomScaleAndCropRect(atMs: sourceMs)
    let croppedSource = cropSourceImage(sourceImage, normalizedTopLeftCrop: cropNorm)

    ctx.saveGState()
    if clippedRadius > 0 {
      let path = CGPath(
        roundedRect: cgVideoRect,
        cornerWidth: clippedRadius,
        cornerHeight: clippedRadius,
        transform: nil
      )
      ctx.addPath(path)
      ctx.clip()
    } else {
      ctx.clip(to: cgVideoRect)
    }
    ctx.interpolationQuality = .high
    ctx.draw(croppedSource, in: cgVideoRect)

    if let camImg = webcamImage,
       let camCfg = recipe.webcamConfig,
       camCfg.enabled
    {
      drawWebcamBubble(
        camImg,
        config: camCfg,
        zoomScale: zoomScale,
        inside: cgVideoRect,
        into: ctx
      )
    }

    if recipe.keystrokesEnabled {
      let activeBadges = evaluateActiveKeystrokes(atMs: sourceMs)
      if !activeBadges.isEmpty {
        drawKeystrokeBadges(activeBadges, inside: cgVideoRect, into: ctx)
      }
    }
    ctx.restoreGState()
  }

  // Gene - Dec, 26, 2026: match VideoZoomEngine.computeWebcamRect layout math and convert to bottom-left CG coordinates
  private static func computeWebcamRect(
    videoRect: CGRect,
    config: StudioWebcamConfig,
    zoomScale: Double
  ) -> (rect: CGRect, cornerRadius: CGFloat) {
    let vw = max(1.0, Double(videoRect.width))
    let vh = max(1.0, Double(videoRect.height))

    let shrink: Double
    if config.shrinkDuringZoom && zoomScale.isFinite && zoomScale > 1.0 {
      let t = min(1.0, max(0.0, (zoomScale - 1.0) / 0.35))
      shrink = 1.0 - 0.30 * smoothstep(t)
    } else {
      shrink = 1.0
    }

    let maxH = max(1.0, vh * 0.6)
    let minH = min(24.0, maxH)
    let h = min(maxH, max(minH, vh * config.sizeRatio * shrink))

    let w: Double
    switch config.shape {
    case "roundedRect":
      w = min(max(minH, vw * 0.42), max(minH, h * (16.0 / 9.0)))
    default:
      w = min(h, vw * 0.6)
    }

    let radius = (config.shape == "circle") ? (min(w, h) / 2.0) : (min(w, h) * 0.16)
    let m = min(vw, vh) * config.marginRatio

    let maxLeft = max(0.0, vw - w)
    let maxTop = max(0.0, vh - h)

    let left: Double
    let top: Double
    switch config.corner {
    case "bottomRight":
      left = min(maxLeft, max(0.0, vw - w - m))
      top = min(maxTop, max(0.0, vh - h - m))
    case "topLeft":
      left = min(maxLeft, max(0.0, m))
      top = min(maxTop, max(0.0, m))
    case "topRight":
      left = min(maxLeft, max(0.0, vw - w - m))
      top = min(maxTop, max(0.0, m))
    default:
      left = min(maxLeft, max(0.0, m))
      top = min(maxTop, max(0.0, vh - h - m))
    }

    let cgX = Double(videoRect.minX) + left
    let cgY = Double(videoRect.minY) + (vh - top - h)
    return (CGRect(x: cgX, y: cgY, width: w, height: h), CGFloat(radius))
  }

  private func drawWebcamBubble(
    _ image: CGImage,
    config: StudioWebcamConfig,
    zoomScale: Double,
    inside cgVideoRect: CGRect,
    into ctx: CGContext
  ) {
    let (bubbleRect, bubbleRadius) = Self.computeWebcamRect(
      videoRect: cgVideoRect,
      config: config,
      zoomScale: zoomScale
    )
    guard bubbleRect.width >= 2, bubbleRect.height >= 2 else { return }

    let clampedRadius = min(bubbleRadius, min(bubbleRect.width, bubbleRect.height) / 2.0)
    let bubblePath = CGPath(
      roundedRect: bubbleRect,
      cornerWidth: clampedRadius,
      cornerHeight: clampedRadius,
      transform: nil
    )

    // Draw drop shadow and dark backing before clipping the video image.
    ctx.saveGState()
    ctx.setShadow(
      offset: CGSize(width: 0, height: -max(2.0, bubbleRect.height * 0.03)),
      blur: max(6.0, bubbleRect.height * 0.12),
      color: CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.42)
    )
    ctx.addPath(bubblePath)
    ctx.setFillColor(CGColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Aspect-fill crop the camera frame to match the bubble aspect ratio.
    let imgW = CGFloat(image.width)
    let imgH = CGFloat(image.height)
    let targetAspect = bubbleRect.width / max(1.0, bubbleRect.height)
    let imgAspect = imgW / max(1.0, imgH)
    let cropRect: CGRect
    if imgAspect > targetAspect {
      let cropW = max(1.0, imgH * targetAspect)
      let cropX = (imgW - cropW) / 2.0
      cropRect = CGRect(x: cropX, y: 0, width: cropW, height: imgH)
    } else {
      let cropH = max(1.0, imgW / max(0.001, targetAspect))
      let cropY = (imgH - cropH) / 2.0
      cropRect = CGRect(x: 0, y: cropY, width: imgW, height: cropH)
    }
    let croppedCam = image.cropping(to: cropRect.integral) ?? image

    ctx.saveGState()
    ctx.addPath(bubblePath)
    ctx.clip()
    if config.mirrored {
      ctx.translateBy(x: bubbleRect.midX, y: bubbleRect.midY)
      ctx.scaleBy(x: -1.0, y: 1.0)
      ctx.translateBy(x: -bubbleRect.midX, y: -bubbleRect.midY)
    }
    ctx.interpolationQuality = .high
    ctx.draw(croppedCam, in: bubbleRect)
    ctx.restoreGState()

    if config.showBorder {
      ctx.saveGState()
      ctx.addPath(bubblePath)
      ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.85))
      ctx.setLineWidth(2.0)
      ctx.strokePath()
      ctx.restoreGState()
    }
  }

  private func cropSourceImage(_ image: CGImage, normalizedTopLeftCrop crop: CGRect) -> CGImage {
    if crop.origin.x <= 0.0001 && crop.origin.y <= 0.0001 &&
      crop.size.width >= 0.9999 && crop.size.height >= 0.9999
    {
      return image
    }
    let srcW = CGFloat(image.width)
    let srcH = CGFloat(image.height)
    guard srcW > 0, srcH > 0 else { return image }

    var pxRect = CGRect(
      x: crop.origin.x * srcW,
      y: crop.origin.y * srcH,
      width: crop.size.width * srcW,
      height: crop.size.height * srcH
    ).integral

    pxRect.origin.x = max(0, min(srcW - 1, pxRect.origin.x))
    pxRect.origin.y = max(0, min(srcH - 1, pxRect.origin.y))
    pxRect.size.width = max(1, min(srcW - pxRect.origin.x, pxRect.size.width))
    pxRect.size.height = max(1, min(srcH - pxRect.origin.y, pxRect.size.height))

    return image.cropping(to: pxRect) ?? image
  }

  private static func smoothstep(_ t: Double) -> Double {
    if !t.isFinite {
      if t.isNaN { return 0.0 }
      return t < 0 ? 0.0 : 1.0
    }
    let x = min(1.0, max(0.0, t))
    return x * x * (3.0 - 2.0 * x)
  }

  private static func computeClampedCropRect(scale: Double, focusX: Double, focusY: Double) -> CGRect {
    if !scale.isFinite || scale <= 1.0001 {
      return CGRect(x: 0, y: 0, width: 1, height: 1)
    }
    let safeFocusX = focusX.isFinite ? min(1.0, max(0.0, focusX)) : 0.5
    let safeFocusY = focusY.isFinite ? min(1.0, max(0.0, focusY)) : 0.5
    let cropW = min(1.0, max(0.05, 1.0 / scale))
    let cropH = cropW
    let left = min(1.0 - cropW, max(0.0, safeFocusX - cropW / 2.0))
    let top = min(1.0 - cropH, max(0.0, safeFocusY - cropH / 2.0))
    return CGRect(x: left, y: top, width: cropW, height: cropH)
  }

  // Gene - Dec, 26, 2026: return animated zoomScale alongside crop rect so webcam shrinkDuringZoom matches preview
  // private func evaluateNormalizedCropRect(atMs positionMs: Int) -> CGRect {
  //   guard recipe.zoomEnabled, !recipe.zoomSegments.isEmpty else {
  //     return CGRect(x: 0, y: 0, width: 1, height: 1)
  //   }
  //
  //   var active: StudioZoomSegment?
  //   for seg in recipe.zoomSegments {
  //     if positionMs >= seg.startMs && positionMs <= seg.endMs {
  //       active = seg
  //       break
  //     }
  //   }
  //   guard let seg = active, seg.durationMs > 0 else {
  //     return CGRect(x: 0, y: 0, width: 1, height: 1)
  //   }
  //
  //   let half = Double(seg.durationMs) / 2.0
  //   let eIn = min(Self.easeInMs, half)
  //   let eOut = min(Self.easeOutMs, half)
  //
  //   var factor = 1.0
  //   if eIn > 0 && Double(positionMs) < Double(seg.startMs) + eIn {
  //     factor = Self.smoothstep(Double(positionMs - seg.startMs) / eIn)
  //   } else if eOut > 0 && Double(positionMs) > Double(seg.endMs) - eOut {
  //     factor = Self.smoothstep(Double(seg.endMs - positionMs) / eOut)
  //   }
  //
  //   let scale = 1.0 + (seg.zoomScale - 1.0) * factor
  //   let (fx, fy) = evaluateFocus(for: seg, atMs: positionMs)
  //   return Self.computeClampedCropRect(scale: scale, focusX: fx, focusY: fy)
  // }
  private func evaluateNormalizedCropRect(atMs positionMs: Int) -> CGRect {
    return evaluateZoomScaleAndCropRect(atMs: positionMs).cropRect
  }

  private func evaluateZoomScaleAndCropRect(atMs positionMs: Int) -> (scale: Double, cropRect: CGRect) {
    guard recipe.zoomEnabled, !recipe.zoomSegments.isEmpty else {
      return (1.0, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    var active: StudioZoomSegment?
    for seg in recipe.zoomSegments {
      if positionMs >= seg.startMs && positionMs <= seg.endMs {
        active = seg
        break
      }
    }
    guard let seg = active, seg.durationMs > 0 else {
      return (1.0, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    let half = Double(seg.durationMs) / 2.0
    let eIn = min(Self.easeInMs, half)
    let eOut = min(Self.easeOutMs, half)

    var factor = 1.0
    if eIn > 0 && Double(positionMs) < Double(seg.startMs) + eIn {
      factor = Self.smoothstep(Double(positionMs - seg.startMs) / eIn)
    } else if eOut > 0 && Double(positionMs) > Double(seg.endMs) - eOut {
      factor = Self.smoothstep(Double(seg.endMs - positionMs) / eOut)
    }

    let scale = 1.0 + (seg.zoomScale - 1.0) * factor
    let (fx, fy) = evaluateFocus(for: seg, atMs: positionMs)
    return (scale, Self.computeClampedCropRect(scale: scale, focusX: fx, focusY: fy))
  }

  private func evaluateFocus(for seg: StudioZoomSegment, atMs positionMs: Int) -> (Double, Double) {
    if !seg.isAutoGenerated || recipe.clickEvents.isEmpty {
      return (seg.focusX, seg.focusY)
    }

    let segClicks = recipe.clickEvents.filter { $0.timestampMs >= seg.startMs && $0.timestampMs <= seg.endMs }
    if segClicks.count <= 1 {
      return (seg.focusX, seg.focusY)
    }

    var fx = segClicks[0].x
    var fy = segClicks[0].y
    for idx in 1..<segClicks.count {
      let click = segClicks[idx]
      if positionMs < click.timestampMs {
        break
      }
      if Double(positionMs) >= Double(click.timestampMs) + Self.panDurationMs {
        fx = click.x
        fy = click.y
      } else {
        let t = Self.smoothstep(Double(positionMs - click.timestampMs) / Self.panDurationMs)
        fx += (click.x - fx) * t
        fy += (click.y - fy) * t
      }
    }
    return (fx, fy)
  }

  private func evaluateActiveKeystrokes(atMs positionMs: Int) -> [(event: StudioKeystrokeEvent, opacity: Double)] {
    guard recipe.keystrokesEnabled, !recipe.keystrokeEvents.isEmpty else {
      return []
    }

    var matching: [StudioKeystrokeEvent] = []
    for event in recipe.keystrokeEvents {
      let elapsed = positionMs - event.timestampMs
      if elapsed >= 0 && elapsed <= Self.keystrokeHoldMs {
        matching.append(event)
      }
    }
    if matching.isEmpty {
      return []
    }

    let visible = matching.suffix(2)
    let fadeIn = min(Double(Self.keystrokeFadeInMs), Double(Self.keystrokeHoldMs) / 2.0)
    let fadeOut = min(Double(Self.keystrokeFadeOutMs), Double(Self.keystrokeHoldMs) / 2.0)

    return visible.map { event in
      let elapsed = Double(positionMs - event.timestampMs)
      var opacity = 1.0
      if fadeIn > 0 && elapsed < fadeIn {
        opacity = min(1.0, max(0.0, elapsed / fadeIn))
      } else if fadeOut > 0 && elapsed > Double(Self.keystrokeHoldMs) - fadeOut {
        opacity = min(1.0, max(0.0, (Double(Self.keystrokeHoldMs) - elapsed) / fadeOut))
      }
      return (event, opacity)
    }
  }

  private func drawKeystrokeBadges(
    _ badges: [(event: StudioKeystrokeEvent, opacity: Double)],
    inside cgVideoRect: CGRect,
    into ctx: CGContext
  ) {
    let uiScale = max(0.55, min(1.85, cgVideoRect.height / 720.0))
    let font = NSFont.systemFont(ofSize: 15.0 * uiScale, weight: .semibold)
    let chipHeight = 30.0 * uiScale
    let minChipWidth = 28.0 * uiScale
    let chipPadH = 9.0 * uiScale
    let chipGap = 5.0 * uiScale
    let chipRadius = 7.0 * uiScale
    let rowGap = 7.0 * uiScale
    let borderWidth = max(1.0, 1.0 * uiScale)
    let marginBottom = max(12.0, cgVideoRect.height * 0.045)
    let marginSide = max(12.0, cgVideoRect.width * 0.035)

    // Put the newest badge at the bottom and stack the older one above it.
    let reversed = Array(badges.reversed())
    for (rowIdx, item) in reversed.enumerated() {
      let alpha = item.opacity
      if alpha <= 0.01 { continue }

      let surfaceColor: CGColor
      let borderColor: CGColor
      let inkNSColor: NSColor
      if recipe.isDark {
        surfaceColor = CGColor(red: 0.095, green: 0.095, blue: 0.11, alpha: 0.88 * alpha)
        borderColor = CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22 * alpha)
        inkNSColor = NSColor(white: 0.98, alpha: 0.98 * alpha)
      } else {
        surfaceColor = CGColor(red: 0.985, green: 0.985, blue: 0.992, alpha: 0.92 * alpha)
        borderColor = CGColor(red: 0.095, green: 0.095, blue: 0.11, alpha: 0.18 * alpha)
        inkNSColor = NSColor(white: 0.09, alpha: 0.96 * alpha)
      }

      let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: inkNSColor,
      ]

      struct MeasuredChip {
        let line: CTLine
        let textWidth: CGFloat
        let ascent: CGFloat
        let descent: CGFloat
        let chipWidth: CGFloat
      }

      var chips: [MeasuredChip] = []
      var totalRowWidth: CGFloat = 0
      for (chipIdx, keyLabel) in item.event.keys.enumerated() {
        let attrStr = NSAttributedString(string: keyLabel, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrStr)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let textW = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let chipW = max(minChipWidth, textW + chipPadH * 2.0)
        chips.append(MeasuredChip(line: line, textWidth: textW, ascent: ascent, descent: descent, chipWidth: chipW))
        totalRowWidth += chipW
        if chipIdx > 0 {
          totalRowWidth += chipGap
        }
      }

      let rowX: CGFloat
      switch recipe.keystrokePosition {
      case "bottomLeft":
        rowX = cgVideoRect.minX + marginSide
      case "bottomRight":
        rowX = cgVideoRect.maxX - marginSide - totalRowWidth
      default:
        rowX = cgVideoRect.midX - totalRowWidth / 2.0
      }
      let rowY = cgVideoRect.minY + marginBottom + CGFloat(rowIdx) * (chipHeight + rowGap)

      var cursorX = rowX
      for chip in chips {
        let chipRect = CGRect(x: cursorX, y: rowY, width: chip.chipWidth, height: chipHeight)
        let chipPath = CGPath(roundedRect: chipRect, cornerWidth: chipRadius, cornerHeight: chipRadius, transform: nil)

        ctx.saveGState()
        ctx.addPath(chipPath)
        ctx.setFillColor(surfaceColor)
        ctx.fillPath()

        ctx.addPath(chipPath)
        ctx.setStrokeColor(borderColor)
        ctx.setLineWidth(borderWidth)
        ctx.strokePath()

        ctx.textMatrix = .identity
        let textX = chipRect.midX - chip.textWidth / 2.0
        let baselineY = chipRect.midY - (chip.ascent - chip.descent) / 2.0
        ctx.textPosition = CGPoint(x: textX, y: baselineY)
        CTLineDraw(chip.line, ctx)
        ctx.restoreGState()

        cursorX += chip.chipWidth + chipGap
      }
    }
  }

  // MARK: Pixel & Audio Helpers

  private func allocatePixelBuffer(pool: CVPixelBufferPool?, width: Int, height: Int) -> CVPixelBuffer? {
    var outBuf: CVPixelBuffer?
    if let pool = pool {
      if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBuf) == kCVReturnSuccess {
        return outBuf
      }
    }
    let attrs: [String: Any] = [
      kCVPixelBufferCGImageCompatibilityKey as String: true,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
    ]
    CVPixelBufferCreate(
      kCFAllocatorDefault,
      width,
      height,
      kCVPixelFormatType_32BGRA,
      attrs as CFDictionary,
      &outBuf
    )
    return outBuf
  }

  private func makeCGImage(from pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> CGImage? {
    var ciImg = CIImage(cvPixelBuffer: pixelBuffer)
    if orientation != .up {
      ciImg = ciImg.oriented(orientation)
    }
    return ciContext.createCGImage(ciImg, from: ciImg.extent)
  }

  private static func cgOrientation(from transform: CGAffineTransform) -> CGImagePropertyOrientation {
    if transform.isIdentity {
      return .up
    }
    if abs(transform.a) < 0.01 && abs(transform.d) < 0.01 {
      if transform.b > 0.5 && transform.c < -0.5 {
        return .right
      }
      if transform.b < -0.5 && transform.c > 0.5 {
        return .left
      }
    }
    if transform.a < -0.5 && transform.d < -0.5 {
      return .down
    }
    return .up
  }

  private static func decodePngCGImage(_ data: Data?) -> CGImage? {
    guard let data = data, !data.isEmpty else { return nil }
    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    return CGImageSourceCreateImageAtIndex(source, 0, nil)
  }

  private static func rebaseAudioSampleBuffer(
    _ sampleBuffer: CMSampleBuffer,
    subtracting startTime: CMTime,
    minPts: CMTime
  ) -> CMSampleBuffer? {
    var timingCount: CMItemCount = 0
    CMSampleBufferGetSampleTimingInfoArray(
      sampleBuffer,
      entryCount: 0,
      arrayToFill: nil,
      entriesNeededOut: &timingCount
    )
    guard timingCount > 0 else { return nil }

    var timingInfo = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: Int(timingCount))
    let queryStatus = CMSampleBufferGetSampleTimingInfoArray(
      sampleBuffer,
      entryCount: timingCount,
      arrayToFill: &timingInfo,
      entriesNeededOut: &timingCount
    )
    guard queryStatus == noErr else { return nil }

    for idx in 0..<timingInfo.count {
      if timingInfo[idx].presentationTimeStamp.isValid {
        var shifted = CMTimeSubtract(timingInfo[idx].presentationTimeStamp, startTime)
        if shifted < .zero { shifted = .zero }
        if shifted < minPts { shifted = minPts }
        timingInfo[idx].presentationTimeStamp = shifted
      }
      if timingInfo[idx].decodeTimeStamp.isValid {
        var shiftedDts = CMTimeSubtract(timingInfo[idx].decodeTimeStamp, startTime)
        if shiftedDts < .zero { shiftedDts = .zero }
        timingInfo[idx].decodeTimeStamp = shiftedDts
      }
    }

    var rebased: CMSampleBuffer?
    let createStatus = CMSampleBufferCreateCopyWithNewTiming(
      allocator: kCFAllocatorDefault,
      sampleBuffer: sampleBuffer,
      sampleTimingEntryCount: timingCount,
      sampleTimingArray: &timingInfo,
      sampleBufferOut: &rebased
    )
    return createStatus == noErr ? rebased : nil
  }
}

