import Carbon.HIToolbox
import Cocoa
import FlutterMacOS
import ImageIO
import MediaPlayer
import UserNotifications
import WebKit

class MainFlutterWindow: NSWindow {
  /// Settings → "keep running after closing the window", sent by Dart (prefs).
  /// On, closing (red button, ⌘W) only hides the window; clicking the Dock icon brings it back.
  static var keepRunning = true

  override func close() {
    guard MainFlutterWindow.keepRunning else { return super.close() }
    guard styleMask.contains(.fullScreen) else { return orderOut(nil) }
    // Hiding a full-screen window would leave an empty Space behind: leave full screen first.
    hideAfterFullScreen = true
    toggleFullScreen(nil)
  }

  private var hideAfterFullScreen = false

  @objc private func didExitFullScreen(_ note: Notification) {
    if let request = pendingMini {
      pendingMini = nil
      enterMini(size: request.size, pinned: request.pinned, restoreFullScreen: true)
      request.reply(true)
    }
    guard hideAfterFullScreen else { return }
    hideAfterFullScreen = false
    orderOut(nil)
  }

  private(set) var roomCapture: RoomCapture?
  let desktopLyrics = DesktopLyrics()
  private let frameStore = WindowFrameStore()
  private var pendingSave: DispatchWorkItem?
  private var windowChannel: FlutterMethodChannel?
  private var renderingSuspended = false
  private var pendingTrim: DispatchWorkItem?

  // A separate panel (e.g. the Dynamic Island) may keep the app active
  // after the main window is closed. Never discard a visible window, a
  // minimized Dock preview, or a window merely covered by another app.
  @objc private func visibilityDidChange(_ note: Notification) {
    let waking = note.name == NSApplication.willUnhideNotification
    setRenderingSuspended(!waking && !isMiniaturized && (NSApp.isHidden || !isVisible))
  }

  override func makeKeyAndOrderFront(_ sender: Any?) {
    setRenderingSuspended(false)
    super.makeKeyAndOrderFront(sender)
  }

  override func orderOut(_ sender: Any?) {
    super.orderOut(sender)
    if !isVisible && !isMiniaturized { setRenderingSuspended(true) }
  }

  private func setRenderingSuspended(_ hidden: Bool) {
    guard renderingSuspended != hidden else { return }
    renderingSuspended = hidden
    windowChannel?.invokeMethod("hidden", arguments: hidden)
    pendingTrim?.cancel()
    pendingTrim = nil
    guard hidden else { return }
    let trim = DispatchWorkItem {
      // Return unused allocator pages after the compositor's idle eviction.
      _ = malloc_zone_pressure_relief(nil, 0)
    }
    pendingTrim = trim
    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2, execute: trim)
  }

  // Keep the normal frame independent from the compact window, including when
  // quitting while pinned or moving the player to a different display.
  private struct NormalWindow {
    let frame: NSRect
    let minSize: NSSize
    let maxSize: NSSize
    let behavior: NSWindow.CollectionBehavior
    let level: NSWindow.Level
    let fullScreen: Bool
  }
  private var normalWindow: NormalWindow?
  private var pendingMini: (id: UUID, size: NSSize, pinned: Bool, reply: (Bool) -> Void)?

  func setMiniMode(enabled: Bool, pinned: Bool, size: NSSize, reply: @escaping (Bool) -> Void) {
    guard pendingMini == nil else { return reply(false) }
    if !enabled {
      if let normal = normalWindow {
        level = normal.level
        maxSize = normal.maxSize
        minSize = normal.minSize
        collectionBehavior = normal.behavior
        let visible = NSScreen.screens.contains { $0.visibleFrame.intersects(normal.frame) }
        let target = visible ? normal.frame : (frameStore.initialFrame() ?? normal.frame)
        setFrame(target, display: true)
        normalWindow = nil
        if normal.fullScreen { toggleFullScreen(nil) }
      }
    } else if let normal = normalWindow {
      // Changing the pin must neither move the player nor replace its restore frame.
      level = pinned ? .floating : normal.level
    } else if styleMask.contains(.fullScreen) {
      // AppKit still owns the frame until the Space transition has finished.
      let id = UUID()
      pendingMini = (id, size, pinned, reply)
      toggleFullScreen(nil)
      DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
        guard let self, let request = self.pendingMini, request.id == id else { return }
        self.pendingMini = nil
        request.reply(false)
      }
      return
    } else {
      enterMini(size: size, pinned: pinned, restoreFullScreen: false)
    }
    reply(true)
  }

  private func enterMini(size: NSSize, pinned: Bool, restoreFullScreen: Bool) {
    if pendingSave != nil { persistFrame() }
    normalWindow = NormalWindow(
      frame: frame, minSize: minSize, maxSize: maxSize, behavior: collectionBehavior,
      level: level, fullScreen: restoreFullScreen)
    var target = NSRect(x: frame.minX, y: frame.maxY - size.height,
                        width: size.width, height: size.height)
    if let area = screen?.visibleFrame {
      target.origin.x = max(area.minX, min(target.minX, area.maxX - size.width))
      target.origin.y = max(area.minY, min(target.minY, area.maxY - size.height))
    }
    collectionBehavior = collectionBehavior.subtracting(.fullScreenPrimary).union(.fullScreenNone)
    minSize = size
    maxSize = size
    if pinned { level = .floating }
    setFrame(target, display: true)
  }

  private var titlebarHeight: CGFloat {
    guard let contentView = contentView else { return 0 }
    return max(0, contentView.bounds.height - contentLayoutRect.height)
  }

  @objc private func titlebarDidChange(_ note: Notification) {
    // AppKit completes its content-layout update after resize/full-screen events.
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.windowChannel?.invokeMethod("titlebarHeight", arguments: self.titlebarHeight)
    }
  }

  /// Moving or resizing sends a stream of these; write once it settles.
  @objc private func frameDidChange(_ note: Notification) {
    guard normalWindow == nil else { return }
    pendingSave?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.persistFrame() }
    pendingSave = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
  }

  /// Writes the frame now; also called by AppDelegate on quit.
  func persistFrame() {
    pendingSave?.cancel()
    pendingSave = nil
    guard normalWindow == nil else { return }
    frameStore.save(self)
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    flutterViewController.backgroundColor = NSColor(red: 0x0B / 255.0, green: 0x0B / 255.0, blue: 0x0D / 255.0, alpha: 1)
    self.contentViewController = flutterViewController

    // Extend the app backdrop behind the transparent native title bar. Flutter
    // reserves AppKit's content-layout inset for controls, not for the backdrop.
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.backgroundColor = flutterViewController.backgroundColor
    self.appearance = NSAppearance(named: .darkAqua)
    self.styleMask.insert([.titled, .closable, .miniaturizable, .resizable])
    self.styleMask.insert(.fullSizeContentView)
    self.collectionBehavior.insert(.fullScreenPrimary)
    self.isMovableByWindowBackground = false
    self.minSize = NSSize(width: CGFloat(YPM_WINDOW_MIN_WIDTH), height: CGFloat(YPM_WINDOW_MIN_HEIGHT))
    // Where it was last time, fitted to the screens there are now; set before
    // the window is first shown so it doesn't jump. AppKit's own state
    // restoration would put back its frame afterwards, unchecked: off.
    self.isRestorable = false
    if let frame = frameStore.initialFrame() {
      self.setFrame(frame, display: true)
    } else {
      self.center()
    }
    for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(frameDidChange(_:)), name: name, object: self)
    }

    RegisterGeneratedPlugins(registry: flutterViewController)
    roomCapture = RoomCapture(messenger: flutterViewController.engine.binaryMessenger)
    NativeGlassPlugin.register(
      with: flutterViewController.registrar(forPlugin: "NativeGlassPlugin"))

    NotificationCenter.default.addObserver(
      self, selector: #selector(didExitFullScreen(_:)),
      name: NSWindow.didExitFullScreenNotification, object: self)

    let channel = FlutterMethodChannel(
      name: "yesplaymusic/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    windowChannel = channel
    for name in [NSApplication.didHideNotification, NSApplication.willUnhideNotification,
                 NSApplication.didUnhideNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(visibilityDidChange(_:)), name: name, object: NSApp)
    }
    for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didBecomeKeyNotification,
                 NSWindow.didDeminiaturizeNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(visibilityDidChange(_:)), name: name, object: self)
    }
    for name in [NSWindow.didResizeNotification, NSWindow.didEnterFullScreenNotification,
                 NSWindow.didExitFullScreenNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(titlebarDidChange(_:)), name: name, object: self)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "titlebarHeight":
        result(titlebarHeight)
      case "hidden":
        result(renderingSuspended)
      case "setMiniMode":
        guard let args = call.arguments as? [String: Any],
              let enabled = args["enabled"] as? Bool,
              let pinned = args["alwaysOnTop"] as? Bool else { return result(false) }
        let size = NSSize(
          width: min(640, max(320, args["width"] as? Int ?? 380)),
          height: min(220, max(104, args["height"] as? Int ?? 104)))
        self.setMiniMode(enabled: enabled, pinned: pinned, size: size) { result($0) }
      case "albumTicks":
        if let steps = call.arguments as? Int, steps > 0 {
          // Ask AppKit for the current input device on each gesture update.
          let performer = NSHapticFeedbackManager.defaultPerformer
          for _ in 0..<steps {
            performer.perform(.alignment, performanceTime: .now)
          }
        }
        result(nil)
      case "setAppIcon":
        if call.arguments == nil {
          MediaSession.shared.setAppIcon(nil)
        } else if let data = call.arguments as? FlutterStandardTypedData,
                  let image = NSImage(data: data.data) {
          MediaSession.shared.setAppIcon(image)
        } else {
          return result(FlutterError(code: "invalid_icon", message: nil, details: nil))
        }
        result(nil)
      case "startDrag":
        if let event = self.currentEvent ?? NSApp.currentEvent {
          self.performDrag(with: event)
        }
        result(nil)
      case "zoom":
        // Match the system title-bar double-click preference for Flutter's
        // draggable header regions as well as the native title bar.
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "Minimize": self.miniaturize(nil)
        case "None": break
        default: self.zoom(nil)
        }
        result(nil)
      case "prefs":
        let a = call.arguments as? [String: Any]
        MainFlutterWindow.keepRunning = a?["keepRunning"] as? Bool ?? false
        if let argb = (a?["backgroundColor"] as? NSNumber)?.uint32Value {
          self.backgroundColor = NSColor(
            srgbRed: CGFloat((argb >> 16) & 0xff) / 255,
            green: CGFloat((argb >> 8) & 0xff) / 255,
            blue: CGFloat(argb & 0xff) / 255, alpha: 1)
        }
        if let dark = a?["dark"] as? Bool {
          self.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    // 系统的「正在播放」和媒体键：见 MediaSession。
    MediaSession.shared.attach(
      FlutterMethodChannel(
        name: "yesplaymusic/media", binaryMessenger: flutterViewController.engine.binaryMessenger))
    DynamicIsland.shared.mainWindow = self

    let lyrics = FlutterMethodChannel(
      name: "sonara/desktop_lyrics", binaryMessenger: flutterViewController.engine.binaryMessenger)
    desktopLyrics.send = { name, args in lyrics.invokeMethod(name, arguments: args) }
    lyrics.setMethodCallHandler { [weak desktopLyrics] call, result in
      guard let overlay = desktopLyrics else { return result(FlutterMethodNotImplemented) }
      let args = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "configure": overlay.configure(args)
      case "update": overlay.update(args)
      case "setCover": overlay.setCover((args["bytes"] as? FlutterStandardTypedData)?.data)
      case "show": overlay.setVisible(true)
      case "hide": overlay.setVisible(false)
      case "setHiddenForPause": overlay.setHiddenForPause(call.arguments as? Bool ?? false)
      case "setLocked": overlay.setLocked(args["locked"] as? Bool ?? false)
      default: return result(FlutterMethodNotImplemented)
      }
      result(nil)
    }
    NotificationCenter.default.addObserver(
      desktopLyrics, selector: #selector(DesktopLyrics.close(_:)),
      name: NSWindow.willCloseNotification, object: self)

    // 全局快捷键：见 GlobalHotkeys。
    GlobalHotkeys.shared.mainWindow = self
    GlobalHotkeys.shared.attach(
      FlutterMethodChannel(
        name: "yesplaymusic/hotkeys", binaryMessenger: flutterViewController.engine.binaryMessenger))

    // Track change system notifications: see TrackNotifications.
    TrackNotifications.shared.mainWindow = self
    TrackNotifications.shared.attach(
      FlutterMethodChannel(
        name: "yesplaymusic/notifications",
        binaryMessenger: flutterViewController.engine.binaryMessenger))

    // 插件的网页登录（host.webSignIn）：见 WebSignIn。
    let signIn = FlutterMethodChannel(
      name: "yesplaymusic/websignin", binaryMessenger: flutterViewController.engine.binaryMessenger)
    signIn.setMethodCallHandler { [weak self] call, result in
      guard call.method == "open", let a = call.arguments as? [String: Any],
        let url = URL(string: a["url"] as? String ?? ""),
        let of = URL(string: a["cookiesOf"] as? String ?? ""),
        let until = a["until"] as? [String], !until.isEmpty
      else { return result(FlutterMethodNotImplemented) }
      if let open = WebSignIn.current {
        open.window.makeKeyAndOrderFront(nil)
        return result(FlutterError(code: "busy", message: "another sign-in window is open", details: nil))
      }
      WebSignIn.current = WebSignIn(
        url: url, cookiesOf: of, until: Set(until), userAgent: a["userAgent"] as? String,
        title: a["title"] as? String ?? "", over: self, result: result)
    }

    super.awakeFromNib()
  }
}

/// Remembers the main window's frame across launches (issue #2526) in
/// window.json in the app's support folder (AppState.supportDir on the Dart
/// side). The rules for fitting it to the screens are shared with the Windows
/// and Linux runners: native/window_placement.h.
final class WindowFrameStore {
  private let url: URL = {
    let root = URL(
      fileURLWithPath: ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
    ).appendingPathComponent("Library/Application Support")
    let current = root.appendingPathComponent("Sonara")
    let legacy = root.appendingPathComponent("MusicPlayerNext")
    let files = FileManager.default
    let useLegacy = !files.fileExists(atPath: current.path) && files.fileExists(atPath: legacy.path)
    return (useLegacy ? legacy : current).appendingPathComponent("window.json")
  }()

  /// Cocoa's y axis points up from the bottom of the primary screen; the
  /// shared code works top-down. This is the line both are measured from.
  private var top: CGFloat? { NSScreen.screens.first?.frame.maxY }

  /// The saved frame fitted to today's screens, or the design size centered on
  /// the primary screen. Nil without any screen.
  func initialFrame() -> NSRect? {
    guard let top = top else { return nil }
    let screens = NSScreen.screens.map { s -> ypm_screen in
      let v = s.visibleFrame  // without the menu bar and the Dock
      return ypm_screen(
        work: ypm_rect(x: v.minX, y: top - v.maxY, width: v.width, height: v.height), scale: 1)
    }
    var saved = ypm_rect()
    var flags: Int32 = 0
    if let text = try? String(contentsOf: url, encoding: .utf8) {
      flags = text.withCString { ypm_window_parse($0, &saved) }
    }
    var limits = ypm_window_default_limits()
    var out = ypm_rect()
    let placed = ypm_window_place(
      &saved, flags, screens, Int32(screens.count), 0, &limits, &out)
    guard placed >= 0 else { return nil }
    return NSRect(x: out.x, y: top - out.y - out.height, width: out.width, height: out.height)
  }

  /// Writes the window's frame, unless it's full screen, zoomed or minimized:
  /// then the last normal frame stays on disk.
  func save(_ window: NSWindow) {
    guard let top = top else { return }
    var state: Int32 = 0
    if window.styleMask.contains(.fullScreen) { state |= YPM_WINDOW_FULLSCREEN }
    if window.isZoomed { state |= YPM_WINDOW_MAXIMIZED }
    if window.isMiniaturized { state |= YPM_WINDOW_MINIMIZED }
    let f = window.frame
    var buf = [CChar](repeating: 0, count: 256)
    let n = ypm_window_save_json(
      ypm_rect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height), 1, state, 1,
      &buf, buf.count)
    guard n > 0 else { return }
    let data = buf.withUnsafeBytes { Data($0.prefix(Int(n))) }
    try? FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? data.write(to: url, options: .atomic)
  }
}

/// The app's menu bar replaces the system Edit menu, so key equivalents never
/// reach this standalone web view. Turn the standard editing shortcuts back
/// into the responder-chain actions they normally trigger.
final class WebSignInView: WKWebView {
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let modifiers = event.modifierFlags.intersection([.command, .shift, .control, .option])
    guard modifiers == .command, let key = event.charactersIgnoringModifiers?.lowercased()
    else { return super.performKeyEquivalent(with: event) }

    let action: Selector
    switch key {
    case "v": action = #selector(NSText.paste(_:))
    case "c": action = #selector(NSText.copy(_:))
    case "x": action = #selector(NSText.cut(_:))
    case "a": action = #selector(NSText.selectAll(_:))
    default: return super.performKeyEquivalent(with: event)
    }
    return NSApp.sendAction(action, to: nil, from: self) || super.performKeyEquivalent(with: event)
  }
}

/// 在单独的小窗口里打开服务自己的登录页。窗口用不落盘的独立存储，和其他网页、
/// 下一次登录都不共享；[until] 里的 Cookie 都出现后关窗，把访问 [cookiesOf]
/// 时会带的 Cookie 请求头交回去。用户关掉窗口就算取消。
final class WebSignIn: NSObject, WKHTTPCookieStoreObserver, NSWindowDelegate {
  static var current: WebSignIn?

  let window: NSWindow
  private let web: WKWebView
  private let target: URL
  private let until: Set<String>
  private var result: FlutterResult?

  init(
    url: URL, cookiesOf: URL, until: Set<String>, userAgent: String?, title: String,
    over parent: NSWindow?, result: @escaping FlutterResult
  ) {
    target = cookiesOf
    self.until = until
    self.result = result
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    web = WebSignInView(frame: NSRect(x: 0, y: 0, width: 480, height: 700), configuration: config)
    if let ua = userAgent, !ua.isEmpty { web.customUserAgent = ua }
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 480, height: 700),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init()
    window.title = title.isEmpty ? "登录" : "登录 \(title)"
    window.isReleasedWhenClosed = false
    window.contentView = web
    window.delegate = self
    if let p = parent {
      window.setFrameOrigin(
        NSPoint(x: p.frame.midX - 240, y: p.frame.midY - 350))
    } else {
      window.center()
    }
    config.websiteDataStore.httpCookieStore.add(self)
    web.load(URLRequest(url: url))
    window.makeKeyAndOrderFront(nil)
  }

  func cookiesDidChange(in store: WKHTTPCookieStore) {
    store.getAllCookies { [weak self] all in
      guard let self = self, self.result != nil else { return }
      let fit = all.filter(self.sentTo)
      guard self.until.isSubset(of: Set(fit.map(\.name))) else { return }
      let header = HTTPCookie.requestHeaderFields(with: fit)["Cookie"] ?? ""
      self.finish(header, nil)
    }
  }

  /// 访问 target 时浏览器会不会带上这个 Cookie。
  private func sentTo(_ c: HTTPCookie) -> Bool {
    let host = (target.host ?? "").lowercased()
    var domain = c.domain.lowercased()
    if domain.hasPrefix(".") { domain.removeFirst() }
    guard host == domain || host.hasSuffix("." + domain) else { return false }
    let path = target.path.isEmpty ? "/" : target.path
    guard path.hasPrefix(c.path) else { return false }
    if c.isSecure && target.scheme != "https" { return false }
    if let exp = c.expiresDate, exp < Date() { return false }
    return true
  }

  private func finish(_ cookie: String?, _ error: FlutterError?) {
    guard let r = result else { return }
    result = nil
    web.configuration.websiteDataStore.httpCookieStore.remove(self)
    r(error ?? cookie)
    if WebSignIn.current === self { WebSignIn.current = nil }
    window.delegate = nil
    window.close()
    web.stopLoading()
  }

  func windowWillClose(_ notification: Notification) {
    finish(nil, FlutterError(code: "cancelled", message: "the sign-in window was closed", details: nil))
  }
}

/// Publishes the active player to macOS Control Center and routes media keys
/// and remote transport controls back to the Flutter player.
final class MediaSession {
  static let shared = MediaSession()
  private var channel: FlutterMethodChannel?
  private var info: [String: Any] = [:]
  private var commandTargets: [(MPRemoteCommand, Any)] = []
  private var artURL = ""
  private var artRevision = 0
  private var artwork: NSImage?
  private var dockArtEnabled = true
  private var dockImage: NSImage?
  private var selectedAppIcon: NSImage?
  private var appliedIcon: NSImage?
  private var playingNow = false
  private var position = 0.0
  private var duration = 0.0
  private var positionAt = ProcessInfo.processInfo.systemUptime

  func setAppIcon(_ image: NSImage?) {
    selectedAppIcon = image
    refreshDockIcon()
  }

  /// A nil selection restores the system-rendered bundle icon.
  private func refreshDockIcon() {
    let artwork = playingNow && dockArtEnabled ? dockImage : nil
    let next = artwork ?? selectedAppIcon
    guard next !== appliedIcon else { return }
    NSApp.applicationIconImage = next
    appliedIcon = next
  }

  func attach(_ channel: FlutterMethodChannel) {
    self.channel?.setMethodCallHandler(nil)
    for (command, target) in commandTargets { command.removeTarget(target) }
    commandTargets.removeAll()
    self.channel = channel
    clear()
    DynamicIsland.shared.send = { [weak self] name, arg in
      self?.send(name, arguments: arg)
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "update":
        guard let arguments = call.arguments as? [String: Any] else {
          return result(FlutterError(code: "invalid_media_update", message: nil, details: nil))
        }
        self.update(arguments)
        result(nil)
      case "clear":
        self.clear()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    let commands = MPRemoteCommandCenter.shared()
    func on(_ command: MPRemoteCommand, _ name: String) {
      let target = command.addTarget { [weak self] _ in
        guard let self = self, !self.info.isEmpty else { return .noSuchContent }
        self.send(name)
        return .success
      }
      commandTargets.append((command, target))
    }
    on(commands.playCommand, "play")
    on(commands.pauseCommand, "pause")
    on(commands.stopCommand, "stop")
    on(commands.togglePlayPauseCommand, "toggle")
    on(commands.nextTrackCommand, "next")
    on(commands.previousTrackCommand, "previous")
    let seekTarget = commands.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let self = self, !self.info.isEmpty, self.duration > 0 else { return .noSuchContent }
      guard let event = event as? MPChangePlaybackPositionCommandEvent,
            event.positionTime.isFinite else { return .commandFailed }
      self.send("seek", arguments: min(self.duration, max(0, event.positionTime)))
      return .success
    }
    commandTargets.append((commands.changePlaybackPositionCommand, seekTarget))
    let shuffleTarget = commands.changeShuffleModeCommand.addTarget { [weak self] event in
      guard let self = self, !self.info.isEmpty else { return .noSuchContent }
      guard let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
      self.send("shuffle", arguments: event.shuffleType != .off)
      return .success
    }
    commandTargets.append((commands.changeShuffleModeCommand, shuffleTarget))
    let repeatTarget = commands.changeRepeatModeCommand.addTarget { [weak self] event in
      guard let self = self, !self.info.isEmpty else { return .noSuchContent }
      guard let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
      let mode: String
      switch event.repeatType {
      case .off: mode = "off"
      case .one: mode = "one"
      case .all: mode = "all"
      @unknown default: return .commandFailed
      }
      self.send("repeat", arguments: mode)
      return .success
    }
    commandTargets.append((commands.changeRepeatModeCommand, repeatTarget))
  }

  private func send(_ name: String, arguments: Any? = nil) {
    // Skipping while paused must not unexpectedly start audio. Explicit play,
    // pause, and toggle commands remain separate actions in the Dart player.
    let argument: Any? = arguments ?? ((name == "next" || name == "previous") ? playingNow as Any : nil)
    channel?.invokeMethod(name, arguments: argument)
  }

  private func setCommandsEnabled(_ enabled: Bool) {
    let commands = MPRemoteCommandCenter.shared()
    for command in [commands.playCommand, commands.pauseCommand, commands.stopCommand,
                    commands.togglePlayPauseCommand, commands.nextTrackCommand,
                    commands.previousTrackCommand, commands.changeShuffleModeCommand,
                    commands.changeRepeatModeCommand] {
      command.isEnabled = enabled
    }
    commands.changePlaybackPositionCommand.isEnabled = enabled && duration > 0
  }

  private func clear() {
    artRevision += 1
    artURL = ""
    artwork = nil
    info.removeAll()
    playingNow = false
    position = 0
    duration = 0
    dockImage = nil
    let center = MPNowPlayingInfoCenter.default()
    center.playbackState = .stopped
    center.nowPlayingInfo = nil
    setCommandsEnabled(false)
    refreshDockIcon()
    DynamicIsland.shared.setArt(nil)
    DynamicIsland.shared.update(title: "", artist: "", duration: 0, position: 0, playing: false)
    DynamicIsland.shared.setEnabled(false)
  }

  private func update(_ arguments: [String: Any]) {
    playingNow = arguments["playing"] as? Bool ?? false
    let suppliedDuration = (arguments["duration"] as? NSNumber)?.doubleValue ?? 0
    duration = suppliedDuration.isFinite ? max(0, suppliedDuration) : 0
    let suppliedPosition = (arguments["position"] as? NSNumber)?.doubleValue ?? 0
    position = suppliedPosition.isFinite ? max(0, suppliedPosition) : 0
    if duration > 0 { position = min(position, duration) }
    positionAt = ProcessInfo.processInfo.systemUptime
    info[MPMediaItemPropertyTitle] = arguments["title"] as? String ?? ""
    info[MPMediaItemPropertyArtist] = arguments["artist"] as? String ?? ""
    info[MPMediaItemPropertyAlbumTitle] = arguments["album"] as? String ?? ""
    info[MPMediaItemPropertyPlaybackDuration] = duration
    info[MPNowPlayingInfoPropertyExternalContentIdentifier] = arguments["key"] as? String
    info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
    info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
    info[MPNowPlayingInfoPropertyPlaybackRate] = playingNow ? 1.0 : 0.0
    if let art = arguments["art"] as? String, art != artURL {
      artRevision += 1
      artURL = art
      info.removeValue(forKey: MPMediaItemPropertyArtwork)
      artwork = nil
      dockImage = nil
      DynamicIsland.shared.setArt(nil)
      loadArt(art, revision: artRevision)
    }
    let commands = MPRemoteCommandCenter.shared()
    commands.changeShuffleModeCommand.currentShuffleType =
      (arguments["shuffle"] as? Bool ?? false) ? .items : .off
    switch arguments["repeatMode"] as? String {
    case "one": commands.changeRepeatModeCommand.currentRepeatType = .one
    case "all": commands.changeRepeatModeCommand.currentRepeatType = .all
    default: commands.changeRepeatModeCommand.currentRepeatType = .off
    }
    setCommandsEnabled(true)
    publish()
    if let dockArt = arguments["dockArt"] as? Bool, dockArt != dockArtEnabled {
      dockArtEnabled = dockArt
      renderDockArt()
    }
    refreshDockIcon()
    let island = DynamicIsland.shared
    if let on = arguments["island"] as? Bool { island.setEnabled(on) }
    island.update(
      title: arguments["title"] as? String ?? "", artist: arguments["artist"] as? String ?? "",
      duration: duration, position: position, playing: playingNow)
  }

  private func publish() {
    // Artwork can arrive seconds after the metadata. Preserve the extrapolated
    // timeline instead of resetting the system scrubber to the old position.
    let elapsed = playingNow ? ProcessInfo.processInfo.systemUptime - positionAt : 0
    let current = position + elapsed
    var snapshot = info
    snapshot[MPNowPlayingInfoPropertyElapsedPlaybackTime] = duration > 0 ? min(duration, current) : current
    let center = MPNowPlayingInfoCenter.default()
    center.nowPlayingInfo = snapshot
    center.playbackState = playingNow ? .playing : .paused
  }

  private func loadArt(_ path: String, revision: Int) {
    guard !path.isEmpty else { return }
    let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path)
    guard let url = url else { return }
    DispatchQueue.global(qos: .utility).async { [weak self] in
      guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
            let image = DockArt.decodeArtwork(data) else { return }
      DispatchQueue.main.async {
        guard let self = self, self.artRevision == revision, !self.info.isEmpty else { return }
        self.artwork = image
        self.info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        DynamicIsland.shared.setArt(image)
        self.renderDockArt()
        self.publish()
      }
    }
  }

  // A preference change may arrive without a new URL. Reuse the system thumbnail.
  private func renderDockArt() {
    dockImage = nil
    guard dockArtEnabled, let artwork else { return }
    let revision = artRevision
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let icon = DockArt.makeImage(artwork: artwork)
      DispatchQueue.main.async {
        guard let self, self.dockArtEnabled, self.artRevision == revision else { return }
        self.dockImage = icon
        self.refreshDockIcon()
      }
    }
  }
}

/// Cuts album art into the macOS app-icon shape for the Dock. The mask is
/// the bundled app icon itself — compiled from Assets.xcassets into
/// AppIcon.icns — so the artwork gets exactly the squircle silhouette,
/// anti-aliased edge and canvas size of the real icon instead of an
/// independently guessed rounded rectangle. The mask is loaded once and
/// reused; the artwork render runs off the main thread only when enabled.
enum DockArt {
  // Supply a 2x Dock icon without requesting a 1024-point AppKit backing image.
  static let iconPoints = 256
  private static let canvasSize = iconPoints * 2

  /// Decode at the largest size used by the system UI, including EXIF orientation.
  static func decodeArtwork(_ data: Data) -> NSImage? {
    let readOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: 1024,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, readOptions),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return NSImage(data: data) }
    return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
  }

  private static let maskLock = NSLock()
  private static var mask: CGImage?
  private static var maskTried = false

  /// The app icon's best representation at canvas size, loaded once. Nil
  /// when the bundle has no loadable icon.
  private static func iconMask() -> CGImage? {
    maskLock.lock()
    defer { maskLock.unlock() }
    if !maskTried {
      maskTried = true
      var image: NSImage?
      // The compiled bundle icon, not NSApp.applicationIconImage or the
      // applicationIconName image, both of which the Dock artwork itself
      // overrides while playing.
      let iconName =
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String)
        .flatMap { $0.isEmpty ? nil : $0 } ?? "AppIcon"
      if let path = Bundle.main.path(forResource: iconName, ofType: "icns") {
        image = NSImage(contentsOfFile: path)
      }
      if let image = image {
        var rect = CGRect(origin: .zero, size: CGSize(width: canvasSize, height: canvasSize))
        mask = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
      }
    }
    return mask
  }

  /// Artwork aspect-filled and center-cropped onto the icon canvas, then
  /// clipped to the icon's alpha silhouette with destination-in blending.
  /// Nil when the mask or the artwork can't be rendered; callers treat that
  /// as "no Dock art" and fall back to the selected icon.
  static func makeImage(artwork: NSImage) -> NSImage? {
    guard let mask = iconMask() else { return nil }
    let size = canvasSize
    var proposed = CGRect(origin: .zero, size: CGSize(width: size, height: size))
    guard let art = artwork.cgImage(forProposedRect: &proposed, context: nil, hints: nil),
      art.width > 0, art.height > 0
    else { return nil }
    guard let ctx = CGContext(
      data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    ctx.interpolationQuality = .high
    let scale = max(CGFloat(size) / CGFloat(art.width), CGFloat(size) / CGFloat(art.height))
    let width = CGFloat(art.width) * scale, height = CGFloat(art.height) * scale
    ctx.saveGState()
    ctx.clip(to: CGRect(x: 0, y: 0, width: size, height: size))
    ctx.draw(
      art,
      in: CGRect(
        x: (CGFloat(size) - width) / 2, y: (CGFloat(size) - height) / 2,
        width: width, height: height))
    ctx.restoreGState()
    ctx.setBlendMode(.destinationIn)
    ctx.draw(mask, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let out = ctx.makeImage() else { return nil }
    return NSImage(cgImage: out, size: NSSize(width: iconPoints, height: iconPoints))
  }
}

/// System-wide global hotkeys via Carbon RegisterEventHotKey (works in background
/// without requiring Accessibility permissions).
final class GlobalHotkeys {
  static let shared = GlobalHotkeys()
  private static let signature: OSType = 0x5950_4D48  // 'YPMH'

  weak var mainWindow: NSWindow?
  private var channel: FlutterMethodChannel?
  private var handlerRef: EventHandlerRef?
  private var hotKeyRefs: [EventHotKeyRef] = []
  private var idToAction: [UInt32: String] = [:]
  private var nextId: UInt32 = 1

  func attach(_ channel: FlutterMethodChannel) {
    self.channel = channel
    installHandlerIfNeeded()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "register":
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        let bindings = args?["bindings"] as? [[String: Any]] ?? []
        let failed = self.register(enabled: enabled, bindings: bindings)
        result(failed)
      case "unregisterAll":
        self.unregisterAll()
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func installHandlerIfNeeded() {
    guard handlerRef == nil else { return }
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard),
      eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, _ -> OSStatus in
        guard let event = event else { return OSStatus(eventNotHandledErr) }
        var hkId = EventHotKeyID()
        let status = GetEventParameter(
          event,
          EventParamName(kEventParamDirectObject),
          EventParamType(typeEventHotKeyID),
          nil,
          MemoryLayout<EventHotKeyID>.size,
          nil,
          &hkId)
        guard status == noErr, hkId.signature == GlobalHotkeys.signature else {
          return OSStatus(eventNotHandledErr)
        }
        GlobalHotkeys.shared.handlePressed(id: hkId.id)
        return noErr
      },
      1,
      &spec,
      nil,
      &handlerRef)
  }

  private func handlePressed(id: UInt32) {
    guard let action = idToAction[id] else { return }
    DispatchQueue.main.async { [weak self] in
      if action == "search" {
        NSApp.activate(ignoringOtherApps: true)
        self?.mainWindow?.makeKeyAndOrderFront(nil)
      }
      self?.channel?.invokeMethod("trigger", arguments: action)
    }
  }

  func unregisterAll() {
    for ref in hotKeyRefs {
      UnregisterEventHotKey(ref)
    }
    hotKeyRefs.removeAll()
    idToAction.removeAll()
  }

  private func register(enabled: Bool, bindings: [[String: Any]]) -> [String] {
    unregisterAll()
    guard enabled else { return [] }
    var failed: [String] = []
    for item in bindings {
      guard let actionId = item["id"] as? String,
        let keyName = item["key"] as? String,
        let vk = Self.virtualKeyCode(for: keyName)
      else {
        if let actionId = item["id"] as? String { failed.append(actionId) }
        continue
      }
      var mods: UInt32 = 0
      if item["ctrl"] as? Bool == true { mods |= UInt32(controlKey) }
      if item["alt"] as? Bool == true { mods |= UInt32(optionKey) }
      if item["shift"] as? Bool == true { mods |= UInt32(shiftKey) }
      if item["meta"] as? Bool == true { mods |= UInt32(cmdKey) }
      guard mods != 0 else {
        failed.append(actionId)
        continue
      }
      let numId = nextId
      nextId = nextId == UInt32.max ? 1 : nextId + 1
      let hkId = EventHotKeyID(signature: Self.signature, id: numId)
      var ref: EventHotKeyRef?
      let status = RegisterEventHotKey(vk, mods, hkId, GetApplicationEventTarget(), 0, &ref)
      if status == noErr, let ref = ref {
        hotKeyRefs.append(ref)
        idToAction[numId] = actionId
      } else {
        failed.append(actionId)
      }
    }
    return failed
  }

  private static func virtualKeyCode(for key: String) -> UInt32? {
    let map: [String: Int] = [
      "A": kVK_ANSI_A, "B": kVK_ANSI_B, "C": kVK_ANSI_C, "D": kVK_ANSI_D,
      "E": kVK_ANSI_E, "F": kVK_ANSI_F, "G": kVK_ANSI_G, "H": kVK_ANSI_H,
      "I": kVK_ANSI_I, "J": kVK_ANSI_J, "K": kVK_ANSI_K, "L": kVK_ANSI_L,
      "M": kVK_ANSI_M, "N": kVK_ANSI_N, "O": kVK_ANSI_O, "P": kVK_ANSI_P,
      "Q": kVK_ANSI_Q, "R": kVK_ANSI_R, "S": kVK_ANSI_S, "T": kVK_ANSI_T,
      "U": kVK_ANSI_U, "V": kVK_ANSI_V, "W": kVK_ANSI_W, "X": kVK_ANSI_X,
      "Y": kVK_ANSI_Y, "Z": kVK_ANSI_Z,
      "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3,
      "4": kVK_ANSI_4, "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7,
      "8": kVK_ANSI_8, "9": kVK_ANSI_9,
      "Space": kVK_Space,
      "ArrowUp": kVK_UpArrow, "ArrowDown": kVK_DownArrow,
      "ArrowLeft": kVK_LeftArrow, "ArrowRight": kVK_RightArrow,
      "F1": kVK_F1, "F2": kVK_F2, "F3": kVK_F3, "F4": kVK_F4,
      "F5": kVK_F5, "F6": kVK_F6, "F7": kVK_F7, "F8": kVK_F8,
      "F9": kVK_F9, "F10": kVK_F10, "F11": kVK_F11, "F12": kVK_F12,
      "Minus": kVK_ANSI_Minus, "Equal": kVK_ANSI_Equal,
      "BracketLeft": kVK_ANSI_LeftBracket, "BracketRight": kVK_ANSI_RightBracket,
      "Semicolon": kVK_ANSI_Semicolon, "Quote": kVK_ANSI_Quote,
      "Comma": kVK_ANSI_Comma, "Period": kVK_ANSI_Period, "Slash": kVK_ANSI_Slash,
    ]
    guard let code = map[key] else { return nil }
    return UInt32(code)
  }
}

/// System notifications for track changes via UserNotifications.
/// Silent banners using a fixed identifier so consecutive track changes
/// replace the previous notification instead of stacking.
final class TrackNotifications: NSObject, UNUserNotificationCenterDelegate {
  static let shared = TrackNotifications()

  weak var mainWindow: NSWindow?
  private var channel: FlutterMethodChannel?
  private var pending: [String: Any]?

  private var available: Bool {
    Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
  }

  func attach(_ channel: FlutterMethodChannel) {
    self.channel = channel
    if available {
      UNUserNotificationCenter.current().delegate = self
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "show":
        if let args = call.arguments as? [String: Any] {
          self.show(args)
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func show(_ args: [String: Any]) {
    guard available else { return }
    let title = (args["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return }

    let center = UNUserNotificationCenter.current()
    center.getNotificationSettings { [weak self] settings in
      guard let self = self else { return }
      switch settings.authorizationStatus {
      case .authorized, .provisional:
        self.deliver(args, center: center)
      case .notDetermined:
        DispatchQueue.main.async {
          self.pending = args
        }
        center.requestAuthorization(options: [.alert]) { [weak self] granted, _ in
          guard let self = self, granted else { return }
          DispatchQueue.main.async {
            guard let next = self.pending else { return }
            self.pending = nil
            self.deliver(next, center: center)
          }
        }
      default:
        break
      }
    }
  }

  private func deliver(_ args: [String: Any], center: UNUserNotificationCenter) {
    let id = (args["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "yesplaymusic.track_change"
    let title = (args["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty else { return }
    let body = (args["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

    let content = UNMutableNotificationContent()
    content.title = title
    if !body.isEmpty {
      content.body = body
    }
    content.sound = nil

    if let artworkPath = args["artworkPath"] as? String, !artworkPath.isEmpty {
      if let attachment = Self.makeAttachment(from: artworkPath) {
        content.attachments = [attachment]
      }
    }

    let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
    center.add(request, withCompletionHandler: nil)
  }

  /// UNNotificationAttachment moves the given file into the system store, so
  /// always copy the cover into a unique temp file first.
  private static func makeAttachment(from path: String) -> UNNotificationAttachment? {
    let source = URL(fileURLWithPath: path)
    let fm = FileManager.default
    guard fm.fileExists(atPath: source.path) else { return nil }
    let ext = source.pathExtension.isEmpty ? "jpg" : source.pathExtension
    let temp = fm.temporaryDirectory.appendingPathComponent("ypm-notif-\(UUID().uuidString).\(ext)")
    do {
      try fm.copyItem(at: source, to: temp)
      return try UNNotificationAttachment(identifier: "cover", url: temp, options: nil)
    } catch {
      try? fm.removeItem(at: temp)
      return nil
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    DispatchQueue.main.async { [weak self] in
      NSApp.activate(ignoringOtherApps: true)
      self?.mainWindow?.makeKeyAndOrderFront(nil)
      completionHandler()
    }
  }
}
