import AppKit
import FlutterMacOS
// Gene - Dec, 02, 2026: Import ImageIO for thread-safe, pixel-exact off-main-thread PNG decoding.
import ImageIO
import Vision

/// Bridges `snipsnap/ocr` to Vision's text recogniser.
///
/// Vision reports normalised boxes with a bottom-left origin; everything here
/// is converted to top-left-origin pixels so Dart only ever sees one
/// convention.
class OcrPlugin: NSObject {
  // Gene - Dec, 7, 2026: retain plugin instance and channel explicitly like CapturePlugin
  private static var sharedInstance: OcrPlugin?
  private var channel: FlutterMethodChannel?

  static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterMethodChannel(
      name: "snipsnap/ocr",
      binaryMessenger: registrar.messenger
    )
    let instance = OcrPlugin()
    instance.channel = channel
    sharedInstance = instance
    channel.setMethodCallHandler { call, result in
      instance.handle(call, result: result)
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "availability":
      result(availability())
    case "recognize":
      guard
        let args = call.arguments as? [String: Any],
        let data = args["png"] as? FlutterStandardTypedData
      else {
        result(FlutterError(code: "bad_args", message: "png bytes missing", details: nil))
        return
      }
      recognize(data.data, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The newest text-recognition revision this Mac supports. Revision 3 needs
  /// macOS 13; the deployment target is 12.0, so revision 2 is the fallback.
  private static var preferredRevision: Int {
    if #available(macOS 13.0, *) {
      return VNRecognizeTextRequestRevision3
    }
    return VNRecognizeTextRequestRevision2
  }

  /// The single place a text request is configured. `availability` and
  /// `recognize` both go through it, so what we advertise can never drift from
  /// what we actually attempt.
  // Gene - Dec, 7, 2026: accept recognitionLevel so fallback passes can reuse the same setup
  // private static func configure(_ request: VNRecognizeTextRequest) {
  //   request.recognitionLevel = .accurate
  //   request.usesLanguageCorrection = true
  //   request.revision = Self.preferredRevision
  //   if #available(macOS 13.0, *) {
  //     request.automaticallyDetectsLanguage = true
  //   }
  // }
  private static func configure(
    _ request: VNRecognizeTextRequest,
    level: VNRequestTextRecognitionLevel = .accurate
  ) {
    request.recognitionLevel = level
    request.usesLanguageCorrection = true
    request.revision = Self.preferredRevision
    if #available(macOS 13.0, *) {
      // Revision 3 can pick the language per image. Without this, Vision
      // silently defaults to `["en_US"]` only.
      request.automaticallyDetectsLanguage = true
    }
  }

  /// The languages `recognize` will actually attempt — *not* everything the
  /// revision is capable of. The two differ on macOS 12; see below.
  private func advertisedLanguages() -> [String] {
    let request = VNRecognizeTextRequest()
    Self.configure(request)

    if #available(macOS 13.0, *) {
      // Auto-detection is on, so any supported language is genuinely on offer.
      // (The class-level query is deprecated as of macOS 12; ask the configured
      // instance instead.)
      return (try? request.supportedRecognitionLanguages()) ?? []
    }

    // macOS 12 / revision 2 has no `automaticallyDetectsLanguage`, so the
    // request runs against a fixed, priority-ordered list — Vision's default,
    // `["en_US"]`. We report exactly that list rather than the wider set the
    // revision could support, because the alternative is worse: widening
    // `recognitionLanguages` to every supported language would degrade accuracy
    // on every capture, including the overwhelmingly common English one, to
    // serve a case nothing can request yet (no caller reads
    // `OcrAvailability.languages`, and there is no language picker). Narrow and
    // honest is also the reversible choice — when a picker exists it can pass a
    // language through and both sides widen together.
    return request.recognitionLanguages
  }

  private func availability() -> [String: Any] {
    let languages = advertisedLanguages()
    if languages.isEmpty {
      return [
        "available": false,
        "reason": "Vision reported no recognition languages on this Mac.",
        "languages": [String](),
      ]
    }
    return ["available": true, "languages": languages]
  }

  private func recognize(_ data: Data, result: @escaping FlutterResult) {
    // Vision is slow enough to stutter the UI, so every step after this point
    // — decode included — runs off the platform thread. `sink` guarantees the
    // reply is delivered exactly once, on the main thread.
    let sink = ResultSink(result)

    DispatchQueue.global(qos: .userInitiated).async {
      // Gene - Dec, 02, 2026: Use thread-safe CGImageSourceCreateWithData instead of AppKit NSImage on background GCD queue.
      // Old implementation:
      // guard
      //   let image = NSImage(data: data),
      //   let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
      // else {
      guard
        let source = CGImageSourceCreateWithData(data as CFData, nil),
        let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
      else {
        sink.send(FlutterError(code: "decode_failed", message: "Could not decode PNG", details: nil))
        return
      }

      let width = CGFloat(cgImage.width)
      let height = CGFloat(cgImage.height)

      // Defence in depth against a hang. Every reply below happens either on
      // success or in the `catch`; if Vision ever exited without replying, the
      // sink drains here so the Dart Future never spins forever.
      defer {
        sink.send(
          FlutterError(
            code: "recognize_failed",
            message: "Vision finished without returning a result.",
            details: nil
          )
        )
      }

      // Gene - Dec, 7, 2026: retry tiny crops upscaled with a quiet border and fall back to .fast when .accurate misses dark Retina UI text
      // Old implementation:
      // let request = VNRecognizeTextRequest { request, error in
      //   if let error = error {
      //     sink.send(
      //       FlutterError(code: "recognize_failed", message: error.localizedDescription, details: nil)
      //     )
      //     return
      //   }
      //   let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
      //   var lines: [[String: Any]] = []
      //   for observation in observations {
      //     guard let candidate = observation.topCandidates(1).first else { continue }
      //     var words: [[String: Any]] = []
      //     for range in candidate.string.wordRanges {
      //       guard let box = try? candidate.boundingBox(for: range) else { continue }
      //       words.append(
      //         Self.rectPayload(
      //           text: String(candidate.string[range]),
      //           box: box.boundingBox,
      //           width: width,
      //           height: height,
      //           confidence: Double(candidate.confidence)
      //         )
      //       )
      //     }
      //     var line = Self.rectPayload(
      //       text: candidate.string,
      //       box: observation.boundingBox,
      //       width: width,
      //       height: height,
      //       confidence: Double(candidate.confidence)
      //     )
      //     line["words"] = words
      //     lines.append(line)
      //   }
      //   sink.send([
      //     "width": Int(width),
      //     "height": Int(height),
      //     "lines": lines,
      //   ])
      // }
      // Self.configure(request)
      // let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
      // do {
      //   try handler.perform([request])
      // } catch {
      //   sink.send(
      //     FlutterError(code: "recognize_failed", message: error.localizedDescription, details: nil)
      //   )
      // }
      do {
        var observations = try Self.performRecognition(on: cgImage, level: .accurate)
        var boxWidth = width
        var boxHeight = height
        var boxScale: CGFloat = 1.0
        var boxPad: CGFloat = 0.0

        if observations.isEmpty, cgImage.width < 240 || cgImage.height < 80,
          let prepared = Self.upscaleAndPad(cgImage)
        {
          if let retry = try? Self.performRecognition(on: prepared.image, level: .accurate),
            !retry.isEmpty
          {
            observations = retry
            boxWidth = CGFloat(prepared.image.width)
            boxHeight = CGFloat(prepared.image.height)
            boxScale = prepared.scale
            boxPad = prepared.pad
          }
        }

        if observations.isEmpty {
          if let fastRetry = try? Self.performRecognition(on: cgImage, level: .fast),
            !fastRetry.isEmpty
          {
            observations = fastRetry
            boxWidth = width
            boxHeight = height
            boxScale = 1.0
            boxPad = 0.0
          }
        }

        let lines = Self.buildLinesPayload(
          observations: observations,
          sourceWidth: boxWidth,
          sourceHeight: boxHeight,
          originalWidth: width,
          originalHeight: height,
          scale: boxScale,
          pad: boxPad
        )
        sink.send([
          "width": Int(width),
          "height": Int(height),
          "lines": lines,
        ])
      } catch {
        sink.send(
          FlutterError(code: "recognize_failed", message: error.localizedDescription, details: nil)
        )
      }
    }
  }

  // Gene - Dec, 7, 2026: run a single Vision text pass synchronously and return observations or throw on error
  private static func performRecognition(
    on cgImage: CGImage,
    level: VNRequestTextRecognitionLevel
  ) throws -> [VNRecognizedTextObservation] {
    var callbackError: Error?
    var observations: [VNRecognizedTextObservation] = []
    let request = VNRecognizeTextRequest { request, error in
      if let error = error {
        callbackError = error
        return
      }
      observations = (request.results as? [VNRecognizedTextObservation]) ?? []
    }
    Self.configure(request, level: level)
    let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
    try handler.perform([request])
    if let callbackError = callbackError {
      throw callbackError
    }
    return observations
  }

  // Gene - Dec, 7, 2026: upscale small crops and add a background-matched quiet border so Vision detects short tight text
  private static func upscaleAndPad(
    _ cgImage: CGImage
  ) -> (image: CGImage, scale: CGFloat, pad: CGFloat)? {
    let minDim = min(cgImage.width, cgImage.height)
    guard minDim > 0 else { return nil }
    let scaleInt = min(4, max(2, Int(ceil(96.0 / Double(minDim)))))
    let padInt = 24
    let outW = cgImage.width * scaleInt + padInt * 2
    let outH = cgImage.height * scaleInt + padInt * 2
    guard outW > 0, outH > 0, outW <= 4096, outH <= 4096 else { return nil }

    // Gene - Dec, 7, 2026: fall back to DeviceRGB for non-RGB color spaces (grayscale/indexed PNGs) so CGContext creation never fails
    let colorSpace =
      (cgImage.colorSpace?.model == .rgb ? cgImage.colorSpace : nil)
      ?? CGColorSpaceCreateDeviceRGB()
    guard
      let ctx = CGContext(
        data: nil,
        width: outW,
        height: outH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
    else {
      return nil
    }
    ctx.interpolationQuality = .high
    // Fill quiet margin with the top-left pixel so light and dark captures keep their edge color.
    if let corner = cgImage.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)) {
      ctx.draw(corner, in: CGRect(x: 0, y: 0, width: outW, height: outH))
    }
    ctx.draw(
      cgImage,
      in: CGRect(
        x: padInt,
        y: padInt,
        width: cgImage.width * scaleInt,
        height: cgImage.height * scaleInt
      )
    )
    guard let outImage = ctx.makeImage() else { return nil }
    return (image: outImage, scale: CGFloat(scaleInt), pad: CGFloat(padInt))
  }

  private static func buildLinesPayload(
    observations: [VNRecognizedTextObservation],
    sourceWidth: CGFloat,
    sourceHeight: CGFloat,
    originalWidth: CGFloat,
    originalHeight: CGFloat,
    scale: CGFloat,
    pad: CGFloat
  ) -> [[String: Any]] {
    var lines: [[String: Any]] = []
    for observation in observations {
      guard let candidate = observation.topCandidates(1).first else { continue }

      var words: [[String: Any]] = []
      for range in candidate.string.wordRanges {
        guard let box = try? candidate.boundingBox(for: range) else { continue }
        words.append(
          Self.rectPayload(
            text: String(candidate.string[range]),
            box: box.boundingBox,
            width: sourceWidth,
            height: sourceHeight,
            originalWidth: originalWidth,
            originalHeight: originalHeight,
            scale: scale,
            pad: pad,
            confidence: Double(candidate.confidence)
          )
        )
      }

      var line = Self.rectPayload(
        text: candidate.string,
        box: observation.boundingBox,
        width: sourceWidth,
        height: sourceHeight,
        originalWidth: originalWidth,
        originalHeight: originalHeight,
        scale: scale,
        pad: pad,
        confidence: Double(candidate.confidence)
      )
      line["words"] = words
      lines.append(line)
    }
    return lines
  }

  /// Converts a Vision normalised, bottom-left-origin box into a top-left
  /// origin pixel rect.
  ///
  /// Vision's `minY`/`maxY` grow upwards from the bottom edge, so the top of
  /// the box measured from the top edge is `1 - maxY`. Width and height are
  /// orientation-independent fractions and only need scaling.
  // Gene - Dec, 7, 2026: support unmapping upscaled+padded retry boxes back to original image pixels
  // private static func rectPayload(
  //   text: String,
  //   box: CGRect,
  //   width: CGFloat,
  //   height: CGFloat,
  //   confidence: Double
  // ) -> [String: Any] {
  //   let x = box.minX * width
  //   let w = box.width * width
  //   let h = box.height * height
  //   let y = (1.0 - box.maxY) * height
  //   return [
  //     "text": text,
  //     "x": Double(x),
  //     "y": Double(y),
  //     "w": Double(w),
  //     "h": Double(h),
  //     "confidence": confidence,
  //   ]
  // }
  private static func rectPayload(
    text: String,
    box: CGRect,
    width: CGFloat,
    height: CGFloat,
    originalWidth: CGFloat,
    originalHeight: CGFloat,
    scale: CGFloat,
    pad: CGFloat,
    confidence: Double
  ) -> [String: Any] {
    let rawX = (box.minX * width - pad) / scale
    let rawY = ((1.0 - box.maxY) * height - pad) / scale
    let rawW = (box.width * width) / scale
    let rawH = (box.height * height) / scale
    let x = max(0.0, min(originalWidth, rawX))
    let y = max(0.0, min(originalHeight, rawY))
    let w = max(0.0, min(originalWidth - x, rawW))
    let h = max(0.0, min(originalHeight - y, rawH))
    return [
      "text": text,
      "x": Double(x),
      "y": Double(y),
      "w": Double(w),
      "h": Double(h),
      "confidence": confidence,
    ]
  }
}

/// Delivers a `FlutterResult` exactly once, always on the main thread.
///
/// The once-only guarantee is the point. `VNImageRequestHandler.perform`
/// invokes the completion handler *synchronously*, so a request that both
/// reports an error to the handler and makes `perform` throw would otherwise
/// call `FlutterResult` twice — which is not allowed.
///
/// The main-thread hop is merely tidiness, not a correctness requirement:
/// `FlutterChannels.h` documents the reply callback as invocable from any
/// thread. It is kept so replies reach Dart from one predictable queue.
private final class ResultSink {
  private let lock = NSLock()
  private var result: FlutterResult?

  init(_ result: @escaping FlutterResult) {
    self.result = result
  }

  func send(_ value: Any?) {
    lock.lock()
    let pending = result
    result = nil
    lock.unlock()

    guard let pending = pending else { return }
    if Thread.isMainThread {
      pending(value)
    } else {
      DispatchQueue.main.async { pending(value) }
    }
  }
}

private extension String {
  /// Ranges of each whitespace-separated word, used for per-word boxes.
  var wordRanges: [Range<String.Index>] {
    var ranges: [Range<String.Index>] = []
    var start: String.Index? = nil
    for index in indices {
      let isSpace = self[index].isWhitespace
      if !isSpace && start == nil {
        start = index
      } else if isSpace, let s = start {
        ranges.append(s..<index)
        start = nil
      }
    }
    if let s = start { ranges.append(s..<endIndex) }
    return ranges
  }
}
