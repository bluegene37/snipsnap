import AppKit

// MARK: - Quick-Access Floating Overlay

// Gene - Dec, 26, 2026: non-activating quick-access floating card stack with hover-paused auto-dismiss and file drag-out
// Gene - Dec, 26, 2026: moved QuickAccessOverlayController and overlay views to SnipSnapNative
public final class QuickAccessOverlayController {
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
  public var onAction: ((String, String) -> Void)?

  public init() {}

  public var isEmpty: Bool {
    cards.isEmpty
  }

  public func showCard(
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

  public func dismissCard(id: String, notifyDart: Bool, animate: Bool = true) {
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

  public func dismissAll(notifyDart: Bool) {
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

  public func showFeedback(id: String, message: String) {
    guard let entry = cards.first(where: { $0.id == id }) else { return }
    entry.view.showFeedback(message)
  }

  public func setTheme(isDark: Bool) {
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
