import AVFoundation
import CoreVideo
import FlutterMacOS
import Foundation

// MARK: - 60fps Native Video Player Texture (AVPlayer + AVPlayerItemVideoOutput + FlutterTexture)

// Gene - Nov, 13, 2026: Declare @unchecked Sendable on MacVideoTexturePlayer (thread-safe via NSLock and main-queue player isolation) to silence Sendable closure warnings in async prepare().
// Gene - Dec, 26, 2026: moved MacVideoTexturePlayer to SnipSnapNative
public final class MacVideoTexturePlayer: NSObject, FlutterTexture, @unchecked Sendable {
  private let videoURL: URL
  private weak var registry: FlutterTextureRegistry?
  private let onProgress: (Int64, Int, Bool) -> Void
  private let onCompleted: (Int64) -> Void

  public private(set) var textureId: Int64 = -1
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

  public init(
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
  public func prepare(completion: @escaping ([String: Any]?) -> Void) {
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

  public func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    pixelLock.lock()
    defer { pixelLock.unlock() }
    guard let buf = currentBuffer else { return nil }
    return Unmanaged.passRetained(buf)
  }

  public func play() {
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

  public func pause() {
    guard !isDisposed else { return }
    isPlaying = false
    player?.pause()
    stopFrameTimer()
    pullCurrentFrame(forceProgress: true)
  }

  public func seek(toMs ms: Int64) {
    guard !isDisposed, let pl = player else { return }
    let clampedMs = max(Int64(0), min(Int64(max(0, totalDurationMs)), ms))
    let target = CMTime(value: clampedMs, timescale: 1000)
    pl.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
      DispatchQueue.main.async {
        self?.pullCurrentFrame(forceProgress: true)
      }
    }
  }

  public func setVolume(_ vol: Float) {
    player?.volume = max(0.0, min(1.0, vol))
  }

  public func setMuted(_ muted: Bool) {
    player?.isMuted = muted
  }

  public func setSpeed(_ speed: Float) {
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

  public func dispose() {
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
