import AppKit
import AVFoundation
// Gene - Dec, 26, 2026: import Carbon.HIToolbox for IsSecureEventInputEnabled and virtual key codes
import Carbon.HIToolbox
import CoreAudio
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

// Gene - Dec, 26, 2026: moved CountdownOverlayWindow, ClickHighlightOverlayWindow, MacAudioMixer, MacScreenRecordingSession, RecordingHudWindow, and RecordingHudView from CapturePlugin.swift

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

public final class CountdownOverlayWindow: NSPanel {
  private let countdownView: CountdownOverlayView

  public init(contentRect: NSRect, initialValue: Int) {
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
  public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  public func updateValue(_ val: Int) {
    countdownView.updateValue(val)
  }

  // Gene - Nov, 13, 2026: Allow non-activating countdown panel to become key so local Escape monitor receives Esc without Accessibility permission.
  // override var canBecomeKey: Bool { return false }
  public override var canBecomeKey: Bool { return true }
  public override var canBecomeMain: Bool { return false }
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

public final class ClickHighlightOverlayWindow: NSPanel {
  private let hlView: ClickHighlightOverlayView
  private var globalMonitor: Any?
  private var localMonitor: Any?

  public init(screen: NSScreen) {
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

  public func stopMonitoring() {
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
  public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  public override var canBecomeKey: Bool { return false }
  public override var canBecomeMain: Bool { return false }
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
public final class MacScreenRecordingSession: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
  private let stateLock = NSLock()
  private var didBeginWriterFinalize: Bool = false
  let targetPath: String
  let thumbnailPath: String
  let displayID: CGDirectDisplayID
  let screenQuartzFrame: CGRect
  let pointRect: CGRect
  let scale: CGFloat
  let fps: Int
  public let recordAudio: Bool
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
  public var isPaused: Bool {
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
  public private(set) var isMicrophoneMuted: Bool = false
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
  public init(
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

  public func setMicrophoneMuted(_ muted: Bool) {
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
  public func currentElapsedMs() -> Int {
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
  public func pause() {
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

  public func resume() {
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

  public func prepareAndStart(excludingWindowNumbers: [Int], completion: @escaping (Bool) -> Void) {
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

  public func stream(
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

  public func stream(_ stream: SCStream, didStopWithError error: Error) {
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
  public func stop(cancel: Bool, completion: @escaping ([String: Any]?) -> Void) {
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

// MARK: - Draggable Live Recording HUD Pill

public class RecordingHudWindow: NSPanel {
  public init(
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
  public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  public override var canBecomeKey: Bool { return true }
  public override var canBecomeMain: Bool { return false }
}

public class RecordingHudView: NSView {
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

  public required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func update(elapsedMs: Int, isPaused: Bool, isMicEnabled: Bool, isMicMuted: Bool) {
    self.elapsedMs = elapsedMs
    self.isPaused = isPaused
    self.isMicEnabled = isMicEnabled
    self.isMicMuted = isMicMuted
    self.needsDisplay = true
  }

  public override func updateTrackingAreas() {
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

  public override func mouseMoved(with event: NSEvent) {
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

  public override func mouseDown(with event: NSEvent) {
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

  public override func mouseDragged(with event: NSEvent) {
    guard isDraggingWindow, let win = window else { return }
    let cur = NSEvent.mouseLocation
    let nextOrigin = NSPoint(
      x: dragWinOrigin.x + (cur.x - dragMouseStart.x),
      y: dragWinOrigin.y + (cur.y - dragMouseStart.y)
    )
    win.setFrameOrigin(nextOrigin)
  }

  public override func mouseUp(with event: NSEvent) {
    isDraggingWindow = false
  }

  public override func draw(_ dirtyRect: NSRect) {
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
