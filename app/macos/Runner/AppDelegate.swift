import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

  /// "Open with" in the Finder, and films dropped on the icon in the Dock.
  override func application(_ application: NSApplication, open urls: [URL]) {
    guard let url = urls.first else { return }
    (mainFlutterWindow as? MainFlutterWindow)?.app?.hand(url.isFileURL ? url.path : url.absoluteString)
  }
}
