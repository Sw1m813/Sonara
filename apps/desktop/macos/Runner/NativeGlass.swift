import Cocoa
import FlutterMacOS

/// A platform view keeps native glass in the same z-order, clip and transform
/// stack as Flutter's foreground. No screen capture or shader emulation is used.
final class NativeGlassPlugin: NSObject, FlutterPlugin {
  static func register(with registrar: FlutterPluginRegistrar) {
    registrar.register(ScrollBlurFactory(), withId: "sonara/scroll-blur")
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
  private var fadeMask: CAGradientLayer?
  private var fade: (top: CGFloat, strength: CGFloat)?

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
      switch call.method {
      case "configure":
        self?.configure(call.arguments)
      case "fade":
        self?.setFade(call.arguments)
      default:
        return result(FlutterMethodNotImplemented)
      }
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
    if fade != nil { updateFadeMask() }
  }

  private func setFade(_ value: Any?) {
    if let pair = value as? [NSNumber], pair.count == 2 {
      fade = (CGFloat(pair[0].doubleValue), CGFloat(pair[1].doubleValue))
    } else {
      fade = nil
    }
    updateFadeMask()
  }

  private func updateFadeMask() {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    guard let fade, bounds.height > 0, fade.top < 24, fade.top + bounds.height > 0 else {
      if let fadeMask, layer?.mask === fadeMask { layer?.mask = nil }
      fadeMask = nil
      return
    }
    if layer == nil { wantsLayer = true }
    let mask = fadeMask ?? CAGradientLayer()
    // AppKit's unflipped y axis points up. Only the part of the 24 pt
    // viewport gradient intersecting this glass view belongs in its mask.
    let start = max(0, -fade.top)
    let end = min(bounds.height, 24 - fade.top)
    func color(at y: CGFloat) -> CGColor {
      let t = min(1, max(0, (fade.top + y) / 24))
      return CGColor(gray: 1, alpha: 1 - fade.strength * (1 - t))
    }
    mask.frame = bounds
    mask.startPoint = CGPoint(x: 0.5, y: 1)
    mask.endPoint = CGPoint(x: 0.5, y: 0)
    mask.locations = [NSNumber(value: Double(start / bounds.height)),
                      NSNumber(value: Double(end / bounds.height))]
    mask.colors = [color(at: start), color(at: end)]
    if fadeMask == nil {
      fadeMask = mask
      layer?.mask = mask
    }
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

/// Composited above the AppKit glass and Flutter foreground slices. The
/// background filter samples just the narrow strip, without a material tint.
private final class ScrollBlurFactory: NSObject, FlutterPlatformViewFactory {
  func create(withViewIdentifier viewId: Int64, arguments args: Any?) -> NSView {
    ScrollBlurView(frame: .zero)
  }
}

private final class ScrollBlurView: NSView {
  private let gradient = CAGradientLayer()

  override init(frame: NSRect) {
    super.init(frame: frame)
    setAccessibilityElement(false)
    wantsLayer = true
    gradient.startPoint = CGPoint(x: 0.5, y: 1)
    gradient.endPoint = CGPoint(x: 0.5, y: 0)
    gradient.colors = [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0.90),
                       CGColor(gray: 1, alpha: 0.35), CGColor(gray: 1, alpha: 0)]
    gradient.locations = [0, 0.28, 0.68, 1]
    layer?.mask = gradient
    if let blur = CIFilter(name: "CIGaussianBlur") {
      blur.setValue(8.0, forKey: kCIInputRadiusKey)
      layer?.backgroundFilters = [blur]
    }
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    gradient.frame = bounds
    CATransaction.commit()
  }
}
