import AVFoundation
import CoreAudio
import FlutterMacOS

/// The channel and the current request live on the main queue. A single worker
/// serializes capture teardown and startup, even when a user cancels and retries.
final class RoomCapture {
  private let channel: FlutterMethodChannel
  private let worker = DispatchQueue(label: "sonara.room.microphone", qos: .userInitiated)
  private var active: RoomCaptureMeasurement?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "sonara/room_capture", binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, reply in
      guard let self else { return reply(FlutterMethodNotImplemented) }
      self.handle(call, reply)
    }
  }

  func close() {
    channel.setMethodCallHandler(nil)
    active?.finish(error: "cancelled")
  }

  private static func inputs() -> [AVCaptureDevice] {
    // Continuity microphones are external audio inputs; no video permission is needed.
    let types: [AVCaptureDevice.DeviceType]
    if #available(macOS 14, *) {
      types = [.microphone, .external]
    } else {
      types = [.builtInMicrophone, .externalUnknown]
    }
    return AVCaptureDevice.DiscoverySession(
      deviceTypes: types, mediaType: .audio, position: .unspecified
    ).devices.filter { $0.isConnected }
  }

  private static func device(_ id: String) -> AVCaptureDevice? {
    if id.isEmpty { return AVCaptureDevice.default(for: .audio) }
    // A disconnected iPhone must never silently become the built-in mic.
    return inputs().first { $0.uniqueID == id }
  }

  private func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any]
    let id = args?["deviceId"] as? String ?? ""
    switch call.method {
    case "headphones":
      worker.async {
        let headphones = RoomOutput.defaultIsHeadphones
        DispatchQueue.main.async { reply(headphones) }
      }
    case "listInputs":
      worker.async {
        let inputs = Self.inputs().map { ["id": $0.uniqueID, "name": $0.localizedName] }
        DispatchQueue.main.async { reply(inputs) }
      }
    case "probe":
      worker.async {
        let device = Self.device(id)
        let permission = AVCaptureDevice.authorizationStatus(for: .audio)
        var error = ""
        if permission == .denied || permission == .restricted {
          error = "permission_denied"
        } else if device == nil || device?.isSuspended == true {
          error = "input_unavailable"
        }
        let info: [String: Any] = [
          "headphones": RoomOutput.defaultIsHeadphones,
          "available": error.isEmpty, "deviceName": device?.localizedName ?? "",
          "sampleRateHz": 48000, "bitDepth": 32, "isLosslessRaw": false, "error": error,
        ]
        DispatchQueue.main.async { reply(info) }
      }
    case "requestPermission":
      AVCaptureDevice.requestAccess(for: .audio) { granted in
        DispatchQueue.main.async { reply(granted) }
      }
    case "recordRawPcm":
      guard active == nil else { return reply(["ok": false, "error": "busy"]) }
      guard let duration = args?["durationMs"] as? Int, (1...15000).contains(duration),
            let request = args?["requestId"] as? Int else {
        return reply(["ok": false, "error": "invalid_arguments"])
      }
      guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
        return reply(["ok": false, "error": "permission_denied"])
      }
      let job = RoomCaptureMeasurement(id: request, queue: worker, duration: duration, ready: { [weak self] in
        self?.channel.invokeMethod("captureReady", arguments: request)
      }, reply: { [weak self] result in
        self?.active = nil
        reply(result)
      })
      active = job
      job.start { Self.device(id) }
    case "cancel":
      let id = args?["requestId"] as? Int
      if id == nil || id == active?.id { active?.finish(error: "cancelled") }
      reply(nil)
    default:
      reply(FlutterMethodNotImplemented)
    }
  }
}

final class RoomCaptureMeasurement: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
  let id: Int
  private let lock = NSLock()
  private var finished = false
  private var isFinished: Bool { lock.withLock { finished } }
  private let queue: DispatchQueue
  private let duration: Int
  private let ready: () -> Void
  private var reply: FlutterResult? // Accessed only from main, cleared exactly once.
  private let session = AVCaptureSession()
  private let output = AVCaptureAudioDataOutput()
  private var observers: [NSObjectProtocol] = []
  private var audio: RoomCapturePCM
  private var started = false

  init(id: Int, queue: DispatchQueue, duration: Int, ready: @escaping () -> Void,
       reply: @escaping FlutterResult) {
    self.id = id
    self.queue = queue
    self.duration = duration
    self.ready = ready
    self.reply = reply
    audio = RoomCapturePCM(milliseconds: duration)
  }

  func start(resolve: @escaping () -> AVCaptureDevice?) {
    // Starting a Continuity input can take seconds. Never tell Dart to play
    // the sweep until this exact session has received its first PCM frames.
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
      if self?.started == false { self?.finish(error: "capture_timeout") }
    }
    queue.async { [self] in
      guard !isFinished else { return }
      guard let mic = resolve(), mic.isConnected, !mic.isSuspended else {
        return fail("input_unavailable")
      }
      guard !isFinished else { return }
      guard let input = try? AVCaptureDeviceInput(device: mic), session.canAddInput(input) else {
        return fail("capture_failed")
      }
      session.addInput(input)
      output.audioSettings = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000,
        AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ]
      guard session.canAddOutput(output) else { return fail("capture_failed") }
      session.addOutput(output)
      output.setSampleBufferDelegate(self, queue: queue)
      observe(AVCaptureDevice.wasDisconnectedNotification, mic, "input_unavailable")
      observe(AVCaptureSession.runtimeErrorNotification, session, "capture_failed")
      observe(AVCaptureSession.wasInterruptedNotification, session, "capture_failed")
      guard !isFinished else { return }
      session.startRunning()
      if !session.isRunning { fail("capture_failed") }
    }
  }

  private func observe(_ event: Notification.Name, _ source: AnyObject, _ error: String) {
    let token = NotificationCenter.default.addObserver(
      forName: event, object: source, queue: nil
    ) { [weak self] _ in self?.fail(error) }
    observers.append(token)
  }

  private func fail(_ error: String) {
    DispatchQueue.main.async { [weak self] in self?.finish(error: error) }
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
                     from connection: AVCaptureConnection) {
    if isFinished || audio.full || sample.numSamples == 0 { return }
    let first = audio.bytes.isEmpty
    guard audio.append(sample) else { return fail("unsupported_format") }
    if first {
      DispatchQueue.main.async { [weak self] in
        guard let self, self.reply != nil else { return }
        self.started = true
        self.ready()
        DispatchQueue.main.asyncAfter(
          deadline: .now() + .milliseconds(self.duration + 2500)
        ) { [weak self] in self?.finish(error: "capture_timeout") }
      }
    }
    if audio.full {
      let bytes = audio.bytes
      DispatchQueue.main.async { [weak self] in self?.finish(samples: bytes) }
    }
  }

  func finish(samples: Data? = nil, error: String = "capture_failed") {
    dispatchPrecondition(condition: .onQueue(.main))
    guard let reply else { return }
    self.reply = nil
    lock.withLock { finished = true }
    queue.async { [self] in
      observers.forEach(NotificationCenter.default.removeObserver)
      observers.removeAll()
      output.setSampleBufferDelegate(nil, queue: nil)
      session.stopRunning()
    }
    guard let samples else { return reply(["ok": false, "error": error]) }
    reply([
      "ok": true, "samples": FlutterStandardTypedData(bytes: samples),
      "sampleRateHz": 48000, "bitDepth": 32, "isLosslessRaw": false,
    ])
  }
}

/// Validate the format negotiated by AVFoundation before exposing samples as
/// little-endian Float32 to the room DSP. The last callback may straddle the end.
struct RoomCapturePCM {
  private let limit: Int
  private(set) var bytes = Data()
  var full: Bool { bytes.count == limit }

  init(milliseconds: Int) {
    limit = milliseconds * 48 * MemoryLayout<Float>.size
    bytes.reserveCapacity(limit)
  }

  mutating func append(_ sample: CMSampleBuffer) -> Bool {
    guard !full, sample.isValid, sample.dataReadiness == .ready,
          let format = sample.formatDescription,
          let description = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
          description.mFormatID == kAudioFormatLinearPCM,
          description.mSampleRate == 48000, description.mChannelsPerFrame == 1,
          description.mBitsPerChannel == 32, description.mBytesPerFrame == 4,
          description.mFormatFlags & kAudioFormatFlagIsFloat != 0,
          description.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
          let block = sample.dataBuffer, sample.numSamples > 0 else { return false }
    let offset = bytes.count
    let count = min(limit - offset, sample.numSamples * 4)
    bytes.count += count
    let status = bytes.withUnsafeMutableBytes { destination in
      CMBlockBufferCopyDataBytes(
        block, atOffset: 0, dataLength: count, destination: destination.baseAddress! + offset)
    }
    if status != noErr { bytes.count = offset }
    return status == noErr
  }
}

/// Resolve the actual output behind mpv's "auto" entry without changing it.
enum RoomOutput {
  private static func ids(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
    -> [UInt32] {
    var address = AudioObjectPropertyAddress(
      mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr,
          size > 0, size.isMultiple(of: 4) else { return [] }
    var values = [UInt32](repeating: 0, count: Int(size) / 4)
    guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &values) == noErr else {
      return []
    }
    return values
  }

  static var defaultIsHeadphones: Bool {
    guard let device = ids(AudioObjectID(kAudioObjectSystemObject),
                           kAudioHardwarePropertyDefaultOutputDevice).first,
          device != kAudioObjectUnknown else { return false }
    let sources = ids(device, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput)
    let streams = ids(device, kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
    let terminals = streams.flatMap { ids($0, kAudioStreamPropertyTerminalType) }
    var name: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout.size(ofValue: name))
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
      mElement: kAudioObjectPropertyElementMain)
    let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name)
    let label = status == noErr ? name?.takeRetainedValue() as String? : nil
    return isHeadphones(sources: sources, terminals: terminals, name: label ?? "")
  }

  static func isHeadphones(sources: [UInt32], terminals: [UInt32], name: String) -> Bool {
    if sources.contains(0x6864706E) // 'hdpn', built-in analog headphone jack
        || terminals.contains(kAudioStreamTerminalTypeHeadphones) { return true }
    let lower = name.lowercased()
    return ["headphone", "headset", "earphone", "earbud", "airpods", "buds",
            "wh-1000", "wf-1000", "quietcomfort", "耳机", "耳機", "耳麦", "耳麥"]
      .contains { lower.contains($0) }
  }
}
