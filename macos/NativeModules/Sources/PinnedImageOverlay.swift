import AppKit

// Gene - Dec, 20, 2026: borderless floating pin panel with hover opacity controls and context menu
// Gene - Dec, 26, 2026: moved PinnedImagePanel and helper views to SnipSnapNative
public final class PinnedImagePanel: NSPanel {
  public let pinId: String
  private let naturalSize: NSSize
  private let pinView: PinnedImageView
  private var isAlwaysOnTop: Bool = true
  private var didClose: Bool = false

  public var onClose: ((String) -> Void)?
  public var onCloseAll: (() -> Void)?
  public var hasMultiplePins: (() -> Bool)?

  public init(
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

  public override var canBecomeKey: Bool { true }
  public override var canBecomeMain: Bool { false }

  public override func cancelOperation(_ sender: Any?) {
    performPinClose()
  }

  public override func keyDown(with event: NSEvent) {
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

  public func setOpacity(_ value: CGFloat) {
    let clamped = max(0.25, min(1.0, value))
    alphaValue = clamped
    pinView.syncOpacitySlider(clamped)
  }

  public func resetToNaturalSize() {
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

  public func toggleAlwaysOnTop() {
    isAlwaysOnTop.toggle()
    level = isAlwaysOnTop ? .floating : .normal
  }

  public func performPinClose() {
    guard !didClose else { return }
    didClose = true
    let cb = onClose
    onClose = nil
    orderOut(nil)
    close()
    cb?(pinId)
  }

  public func closeWithoutCallback() {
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
