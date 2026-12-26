import AppKit
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation

// Gene - Dec, 26, 2026: moved MacWebcamRecorder, WebcamPreviewContentView, and WebcamPreviewPanel from CapturePlugin.swift

// Gene - Dec, 26, 2026: add MacWebcamRecorder to record pause-synced H.264 companion webcam MP4
public final class MacWebcamRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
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

  public init(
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

  public func prepareAndStart() -> AVCaptureSession? {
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

  public func captureOutput(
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

  public func stop(cancel: Bool, completion: @escaping @Sendable (String?) -> Void) {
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
public final class WebcamPreviewPanel: NSPanel {
  private var previewLayer: AVCaptureVideoPreviewLayer?

  public init(captureSession: AVCaptureSession, on screen: NSScreen, mirrored: Bool) {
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

  public override var canBecomeKey: Bool { false }
  public override var canBecomeMain: Bool { false }

  public func closeAndDetach() {
    previewLayer?.session = nil
    previewLayer?.removeFromSuperlayer()
    previewLayer = nil
    orderOut(nil)
  }
}
