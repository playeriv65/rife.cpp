import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private(set) var app: AppWindow?

  // Without a frame, as the small window is, it would get no keys
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }

  override func awakeFromNib() {
    let controller = FlutterViewController()
    let place = frame
    contentViewController = controller
    setFrame(place, display: true)
    center()
    setFrameAutosaveName("main")  // where it was the last time
    tabbingMode = .disallowed

    RegisterGeneratedPlugins(registry: controller)
    app = AppWindow(self, controller)

    super.awakeFromNib()
  }
}
