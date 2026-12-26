import AppKit
import AVFoundation
import CoreGraphics
import CoreMedia
import Foundation

// Gene - Dec, 26, 2026: moved CaptureOverlayWindow, OverlayMicLevelMonitor, and CaptureOverlayView from CapturePlugin.swift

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
public class CaptureOverlayWindow: NSPanel {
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
  public init(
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

  public func clearOverlaySelection() {
    (contentView as? CaptureOverlayView)?.resetSelectionToIdle()
  }

  // Gene - Nov, 13, 2026: Bypass AppKit constrainFrameRect so panels on secondary monitors never snap onto the primary screen.
  public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  public func stopOverlayResources() {
    (contentView as? CaptureOverlayView)?.stopMicMonitor()
  }

  // Key but never main: key is what routes the cancel keys here, and a
  // non-activating panel can take it without the app becoming active. Main
  // would drag the rest of the app — and its Space — along with it.
  public override var canBecomeKey: Bool {
    return true
  }

  public override var canBecomeMain: Bool {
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
    // Gene - Dec, 26, 2026: use shared audio device enumerator in SnipSnapNative
    // let devices = CapturePlugin.enumerateAudioInputDevices()
    let devices = enumerateMacAudioInputDevices()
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
