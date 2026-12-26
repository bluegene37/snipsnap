import AppKit
// Gene - Nov, 08, 2026: Added AVFoundation and CoreMedia imports for native H.264 MP4 screen & area recording, frame extraction, and video trimming.
// Gene - Nov, 13, 2026: Added ScreenCaptureKit, ImageIO, and UniformTypeIdentifiers for 60fps system-audio screen recording and GIF export.
import AVFoundation
// Gene - Dec, 26, 2026: import Carbon.HIToolbox for IsSecureEventInputEnabled and virtual key codes
// Gene - Dec, 26, 2026: Carbon.HIToolbox moved with keystroke capture to ScreenRecordingEngine.swift
// import Carbon.HIToolbox
import CoreAudio
import CoreGraphics
import CoreMedia
import CoreVideo
import FlutterMacOS
import ImageIO
import ScreenCaptureKit
// Gene - Dec, 26, 2026: import local SnipSnapNative pod module
import SnipSnapNative
import UniformTypeIdentifiers

// Gene - Dec, 26, 2026: moved OverlayRecordOptions, UncheckedSendableBox, and WeakSendableBox to macos/NativeModules/Sources/SnipSnapNativeShared.swift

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

  // Gene - Dec, 26, 2026: delegate audio input device listing to SnipSnapNative
  static func enumerateAudioInputDevices() -> [[String: Any]] {
    // let deviceTypes: [AVCaptureDevice.DeviceType]
    // if #available(macOS 14.0, *) {
    //   deviceTypes = [.microphone, .external]
    // } else {
    //   deviceTypes = [.builtInMicrophone, .externalUnknown]
    // }
    // let discovery = AVCaptureDevice.DiscoverySession(
    //   deviceTypes: deviceTypes,
    //   mediaType: .audio,
    //   position: .unspecified
    // )
    // let defaultUID = AVCaptureDevice.default(for: .audio)?.uniqueID
    // var list: [[String: Any]] = []
    // for dev in discovery.devices {
    //   list.append([
    //     "id": dev.uniqueID,
    //     "name": dev.localizedName,
    //     "isDefault": (dev.uniqueID == defaultUID)
    //   ])
    // }
    // return list
    return enumerateMacAudioInputDevices()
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

// Gene - Dec, 26, 2026: moved CaptureOverlayWindow, OverlayMicLevelMonitor, and CaptureOverlayView to macos/NativeModules/Sources/CaptureOverlay.swift

// Gene - Dec, 26, 2026: moved ScrollingGuideWindow, ScrollingGuideView, ScrollingHudWindow, and ScrollingHudView to macos/NativeModules/Sources/ScrollingCaptureHud.swift

// Gene - Dec, 26, 2026: moved CountdownOverlayWindow, ClickHighlightOverlayWindow, MacAudioMixer, MacScreenRecordingSession, RecordingHudWindow, and RecordingHudView to macos/NativeModules/Sources/ScreenRecordingEngine.swift

// Gene - Dec, 26, 2026: moved StopRecordingResultHolder to macos/NativeModules/Sources/SnipSnapNativeShared.swift

// Gene - Dec, 26, 2026: moved MacWebcamRecorder, WebcamPreviewContentView, and WebcamPreviewPanel to macos/NativeModules/Sources/WebcamRecorder.swift

// Gene - Dec, 26, 2026: moved MacVideoTexturePlayer to macos/NativeModules/Sources/VideoTexturePlayer.swift

// Gene - Dec, 26, 2026: moved PinnedImagePanel, PinHudPillView, and PinnedImageView to macos/NativeModules/Sources/PinnedImageOverlay.swift

// Gene - Dec, 26, 2026: moved QuickAccessOverlayController and overlay views to macos/NativeModules/Sources/QuickAccessOverlay.swift

// Gene - Dec, 26, 2026: moved StudioExportRecipe and VideoStudioExporter to macos/NativeModules/Sources/VideoStudioExporter.swift
