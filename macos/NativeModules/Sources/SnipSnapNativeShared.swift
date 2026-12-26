import AVFoundation
import Foundation

// Gene - Nov, 13, 2026: Shared configuration passed into/out of the Snagit interactive pre-recording overlay.
// Gene - Dec, 26, 2026: moved shared recording types and audio enumeration to SnipSnapNative
public struct OverlayRecordOptions {
  public var fps: Int = 60
  public var recordMic: Bool = false
  public var micDeviceId: String? = nil
  public var recordSystemAudio: Bool = true
  public var recordCursor: Bool = true
  public var highlightClicks: Bool = true
  public var isFullScreen: Bool = false

  public init(
    fps: Int = 60,
    recordMic: Bool = false,
    micDeviceId: String? = nil,
    recordSystemAudio: Bool = true,
    recordCursor: Bool = true,
    highlightClicks: Bool = true,
    isFullScreen: Bool = false
  ) {
    self.fps = fps
    self.recordMic = recordMic
    self.micDeviceId = micDeviceId
    self.recordSystemAudio = recordSystemAudio
    self.recordCursor = recordCursor
    self.highlightClicks = highlightClicks
    self.isFullScreen = isFullScreen
  }
}

// Gene - Nov, 13, 2026: Lightweight @unchecked Sendable wrapper for non-Sendable AVAssetExportSession across completion closures.
public struct UncheckedSendableBox<T>: @unchecked Sendable {
  public let value: T

  public init(value: T) {
    self.value = value
  }
}

// Gene - Dec, 26, 2026: weak @unchecked Sendable wrapper for CapturePlugin callbacks
public final class WeakSendableBox<T: AnyObject>: @unchecked Sendable {
  public weak var value: T?

  public init(_ value: T) {
    self.value = value
  }
}

// Gene - Dec, 26, 2026: thread-safe holder for combining screen and webcam stop results
public final class StopRecordingResultHolder: @unchecked Sendable {
  private let lock = NSLock()
  private var screenInfo: [String: Any]?
  private var webcamPath: String?

  public init() {}

  public func setScreenInfo(_ info: [String: Any]?) {
    lock.lock()
    screenInfo = info
    lock.unlock()
  }

  public func setWebcamPath(_ path: String?) {
    lock.lock()
    webcamPath = path
    lock.unlock()
  }

  public func snapshot() -> ([String: Any]?, String?) {
    lock.lock()
    let info = screenInfo
    let cam = webcamPath
    lock.unlock()
    return (info, cam)
  }
}

public func enumerateMacAudioInputDevices() -> [[String: Any]] {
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
