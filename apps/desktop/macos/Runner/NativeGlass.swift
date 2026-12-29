import Cocoa
import FlutterMacOS

/// A platform view keeps native glass in the same z-order, clip and transform
/// stack as Flutter's foreground. No screen capture or shader emulation is used.
final class NativeGlassPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    registrar.register(
      NativeGlassFactory(messenger: registrar.messenger), withId: "sonara/native-glass")
  }
}

private final class NativeGlassFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger

  init(messenger: FlutterBinaryMessenger) {
    self.messenger = messenger
    super.init()
  }

  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    NativeGlassView(id: viewId, arguments: args, messenger: messenger)
  }

  func createArgsCodec() -> (FlutterMessageCodec & NSObjectProtocol)? {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

private final class NativeGlassView: NSView {
  private let effect: NSView
  private let channel: FlutterMethodChannel

  init(id: Int64, arguments: Any?, messenger: FlutterBinaryMessenger) {
    if #available(macOS 26.0, *) {
      let glass = NSGlassEffectView()
      glass.style = .regular
      effect = glass
    } else {
      let vibrancy = NSVisualEffectView()
      vibrancy.material = .popover
      vibrancy.blendingMode = .withinWindow
      vibrancy.state = .followsWindowActiveState
      vibrancy.wantsLayer = true
      effect = vibrancy
    }
    channel = FlutterMethodChannel(name: "sonara/native-glass/\(id)", binaryMessenger: messenger)
    super.init(frame: .zero)
    if #available(macOS 26.0, *) {
      // Flutter bounds each platform view to a rectangle. Clip AppKit's outer
      // shadow to the glass outline before it reaches those square corners.
      wantsLayer = true
      layer?.cornerCurve = .continuous
      layer?.masksToBounds = true
    }
    setAccessibilityElement(false)
    effect.setAccessibilityElement(false)
    effect.autoresizingMask = [.width, .height]
    addSubview(effect)
    configure(arguments)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "configure" else {
        return result(FlutterMethodNotImplemented)
      }
      self?.configure(call.arguments)
      result(nil)
    }
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  deinit { channel.setMethodCallHandler(nil) }

  // Only Flutter's foreground is interactive. Returning nil here also keeps
  // native NSView hit testing from swallowing scroll, drag or window gestures.
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    effect.frame = bounds
  }

  private func configure(_ arguments: Any?) {
    guard let values = arguments as? [String: Any] else { return }
    appearance = NSAppearance(named: (values["dark"] as? Bool ?? false) ? .darkAqua : .aqua)
    let radius = max(0, (values["cornerRadius"] as? NSNumber)?.doubleValue ?? 0)
    if #available(macOS 26.0, *), let glass = effect as? NSGlassEffectView {
      layer?.cornerRadius = radius
      glass.cornerRadius = radius
      if let argb = (values["tint"] as? NSNumber)?.uint32Value {
        glass.tintColor = NSColor(
          srgbRed: CGFloat((argb >> 16) & 0xff) / 255,
          green: CGFloat((argb >> 8) & 0xff) / 255,
          blue: CGFloat(argb & 0xff) / 255,
          alpha: CGFloat((argb >> 24) & 0xff) / 255)
      }
    } else {
      effect.layer?.cornerRadius = radius
      effect.layer?.masksToBounds = true
    }
  }
}
