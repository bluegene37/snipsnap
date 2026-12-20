import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    // Gene - Nov, 13, 2026: Keep app alive when main window is hidden or closed during active screen recording or capture selection.
    // Old implementation:
    // return true
    // Gene - Dec, 20, 2026: also keep app alive while close-to-menu-bar is enabled
    // return !CapturePlugin.isCaptureOrRecordingActive
    return !CapturePlugin.shouldKeepAliveWithoutWindows
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      CapturePlugin.showMainWindow()
    }
    return true
  }

  override func applicationWillTerminate(_ notification: Notification) {
    CapturePlugin.prepareForTermination()
    super.applicationWillTerminate(notification)
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
