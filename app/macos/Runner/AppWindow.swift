import Cocoa
import FlutterMacOS

/// The part of the window that belongs to the player: mpv draws into its layer (players/mpv, context_macembed.m).
private final class FilmView: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layerContentsRedrawPolicy = .never
    postsFrameChangedNotifications = true
  }
  required init?(coder: NSCoder) { fatalError("not from a xib") }

  override func makeBackingLayer() -> CALayer {
    let layer = CAMetalLayer()
    layer.isOpaque = true
    layer.backgroundColor = .black
    return layer
  }
  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    layer?.contentsScale = window?.backingScaleFactor ?? 1
  }
  // Mouse and dropped files are for Flutter
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// What lib/src/desktop/native_window.dart asks of the window.
final class AppWindow: NSObject, NSWindowDelegate {
  private unowned let window: NSWindow
  private unowned let controller: FlutterViewController
  private let channel: FlutterMethodChannel
  private var film: FilmView?

  /// Whether the window shall cover the screen. While macOS moves it there or back it takes no other order.
  private var wantsFullScreen = false
  private var turning = false

  /// As it was before it became a small one.
  private var large: (frame: NSRect, style: NSWindow.StyleMask)?

  /// A film that was handed over before Dart asked.
  private var handed: String?
  private var asked = false

  init(_ window: NSWindow, _ controller: FlutterViewController) {
    self.window = window
    self.controller = controller
    channel = FlutterMethodChannel(name: "app_window", binaryMessenger: controller.engine.binaryMessenger)
    super.init()
    window.delegate = self
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      result(self.respond(call.method, call.arguments))
    }
  }

  func hand(_ film: String) {
    if asked {
      channel.invokeMethod("handed", arguments: film)
    } else {
      handed = film
    }
  }

  private func respond(_ method: String, _ arguments: Any?) -> Any? {
    let on = arguments as? Bool ?? false
    switch method {
    case "handed":
      asked = true
      return handed
    case "createPicture":
      return createPicture()
    case "placePicture":
      guard let film, let place = arguments as? [Int] else { return nil }
      let height = controller.view.bounds.height
      film.frame = NSRect(x: place[0], y: Int(height) - place[1] - place[3], width: place[2], height: place[3])
      film.isHidden = false
    case "hidePicture":
      film?.isHidden = true
    case "setFullScreen":
      wantsFullScreen = on
      afterDart { self.turn() }
    case "setSmall":
      let ratio = (arguments as? NSNumber)?.doubleValue
      afterDart { self.setSmall(ratio) }
    case "setOnTop":
      window.level = on ? .floating : .normal
    case "copyPicture":
      return copyPicture(arguments as? [Any])
    case "drag":
      drag()
    case "setTitle":
      window.title = arguments as? String ?? ""
    case "setDark":
      window.appearance = on ? NSAppearance(named: .darkAqua) : nil
    default:
      return FlutterMethodNotImplemented
    }
    return nil
  }

  /// Flutter's view, when its size changes, waits up to a second for Dart to draw the new one, and Dart cannot while its call is answered.
  private func afterDart(_ change: @escaping () -> Void) { DispatchQueue.main.async(execute: change) }

  private func createPicture() -> Int {
    let view =
      film
      ?? {
        let view = FilmView(frame: controller.view.bounds)
        view.isHidden = true
        view.autoresizingMask = [.width, .height]  // until Dart says the new place
        controller.backgroundColor = .clear  // the film is seen through the hole that Dart leaves
        controller.view.addSubview(view, positioned: .below, relativeTo: nil)
        film = view
        return view
      }()
    return Int(bitPattern: Unmanaged.passUnretained(view).toOpaque())
  }

  // MARK: full screen

  private var isFullScreen: Bool { window.styleMask.contains(.fullScreen) }

  private func turn() {
    if !turning && wantsFullScreen != isFullScreen { window.toggleFullScreen(nil) }
  }

  private func turned() {
    turning = false
    turn()
  }

  /// Also by the green button and by the menu, which the player has to hear of.
  private func turns(to on: Bool) {
    turning = true
    if wantsFullScreen == on { return }
    wantsFullScreen = on
    channel.invokeMethod("fullScreen", arguments: on)
  }

  func windowWillEnterFullScreen(_ notification: Notification) { turns(to: true) }
  func windowDidEnterFullScreen(_ notification: Notification) { turned() }
  func windowWillExitFullScreen(_ notification: Notification) { turns(to: false) }
  func windowDidExitFullScreen(_ notification: Notification) { turned() }

  // MARK: size

  func windowWillStartLiveResize(_ notification: Notification) { channel.invokeMethod("dragged", arguments: "size") }
  func windowDidEndLiveResize(_ notification: Notification) { channel.invokeMethod("dragged", arguments: "none") }

  /// A small window without a frame in the corner of the screen, above all others, and back.
  private func setSmall(_ ratio: Double?) {
    if let ratio {
      if large == nil { large = (window.frame, window.styleMask) }
      let area = (window.screen ?? NSScreen.main)?.visibleFrame ?? window.frame
      let width = max(400, area.width / 4)
      let size = NSSize(width: width, height: (width / ratio).rounded())
      window.styleMask = [.borderless, .resizable]
      window.setFrame(
        NSRect(origin: NSPoint(x: area.maxX - size.width - 24, y: area.minY + 24), size: size), display: true)
      window.level = .floating
      window.collectionBehavior.insert(.canJoinAllSpaces)
    } else if let before = large {
      large = nil
      window.styleMask = before.style
      window.setFrame(before.frame, display: true)
      window.level = .normal
      window.collectionBehavior.remove(.canJoinAllSpaces)
    }
    window.makeFirstResponder(controller.view)  // which a new frame takes away
  }

  private func drag() {
    // The press itself, which `performDrag` wants, is over when Dart says that the mouse moves
    let press = NSEvent.mouseEvent(
      with: .leftMouseDown, location: window.mouseLocationOutsideOfEventStream, modifierFlags: [],
      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
      clickCount: 1, pressure: 1)
    if let press, NSEvent.pressedMouseButtons & 1 != 0 { window.performDrag(with: press) }
  }

  private func copyPicture(_ picture: [Any]?) -> Bool {
    guard let picture, let width = picture[0] as? Int, let height = picture[1] as? Int,
      let pixels = (picture[2] as? FlutterStandardTypedData)?.data, let source = CGDataProvider(data: pixels as CFData),
      let image = CGImage(
        width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 4 * width,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: source, decode: nil,
        shouldInterpolate: false, intent: .defaultIntent)
    else { return false }
    NSPasteboard.general.clearContents()
    return NSPasteboard.general.writeObjects([NSImage(cgImage: image, size: .zero)])
  }
}
