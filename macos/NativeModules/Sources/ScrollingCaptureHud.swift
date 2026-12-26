import AppKit

// MARK: - Native Floating Scrolling Capture HUD & Guide Frame

// Gene - Oct, 27, 2026: Native floating HUD and viewport outline classes for panoramic scrolling capture.
// Gene - Dec, 26, 2026: moved scrolling capture guide and HUD windows to SnipSnapNative

public class ScrollingGuideWindow: NSPanel {
  public init(contentRect: NSRect) {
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
  public override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    return frameRect
  }

  public override var canBecomeKey: Bool { return false }
  public override var canBecomeMain: Bool { return false }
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

public class ScrollingHudWindow: NSPanel {
  public init(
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

  public override var canBecomeKey: Bool { return true }
  public override var canBecomeMain: Bool { return false }
}

public class ScrollingHudView: NSView {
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

  public init(frame: NSRect, onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
    self.onDone = onDone
    self.onCancel = onCancel
    super.init(frame: frame)
    self.wantsLayer = true
  }

  public required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  public func update(height: Int, frameCount: Int) {
    self.height = height
    self.frameCount = frameCount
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
    let point = convert(event.locationInWindow, from: nil)
    let dHot = !doneRect.isEmpty && doneRect.contains(point)
    let cHot = !cancelRect.isEmpty && cancelRect.contains(point)
    if dHot != doneHot || cHot != cancelHot {
      doneHot = dHot
      cancelHot = cHot
      needsDisplay = true
    }
  }

  public override func resetCursorRects() {
    if !doneRect.isEmpty {
      addCursorRect(doneRect, cursor: .pointingHand)
    }
    if !cancelRect.isEmpty {
      addCursorRect(cancelRect, cursor: .pointingHand)
    }
  }

  public override func mouseDown(with event: NSEvent) {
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

  public override func draw(_ dirtyRect: NSRect) {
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
