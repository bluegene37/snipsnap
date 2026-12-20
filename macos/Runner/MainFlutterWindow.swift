import Cocoa
import FlutterMacOS

// Gene - Dec, 20, 2026: hide main window to menu bar on close when close-to-menu-bar is enabled
// class MainFlutterWindow: NSWindow {
class MainFlutterWindow: NSWindow, NSWindowDelegate {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(NSRect(x: windowFrame.origin.x, y: windowFrame.origin.y, width: 1360, height: 850), display: true)
    self.minSize = NSSize(width: 960, height: 640)
    self.center()

    RegisterGeneratedPlugins(registry: flutterViewController)
    OcrPlugin.register(with: flutterViewController.registrar(forPlugin: "OcrPlugin"))
    CapturePlugin.register(with: flutterViewController.registrar(forPlugin: "CapturePlugin"))
    CapturePlugin.attachMainWindow(self)
    self.delegate = self

    super.awakeFromNib()
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if CapturePlugin.shouldHideOnClose {
      CapturePlugin.hideMainWindowToMenuBar(sender)
      return false
    }
    return true
  }
}
