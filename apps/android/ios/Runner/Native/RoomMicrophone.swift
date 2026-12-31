import AVFoundation
import Flutter
import UIKit

// The tap only copies the first channel into a bounded buffer. Conversion runs
// after stopping the engine, on the same queue as playback session changes.
final class RoomSamples: @unchecked Sendable {
    private let lock = NSLock()
    private let samples: AVAudioPCMBuffer
    private var sealed = false

    init?(rate: Double, milliseconds: Int) {
        guard (32000...192000).contains(rate), (1000...8000).contains(milliseconds),
              let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: mono,
                                             frameCapacity: AVAudioFrameCount(rate * Double(milliseconds) / 1000))
        else { return nil }
        samples = buffer
    }

    @discardableResult
    func append(_ buffer: AVAudioPCMBuffer) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !sealed, buffer.format.sampleRate == samples.format.sampleRate,
              !buffer.format.isInterleaved, let input = buffer.floatChannelData?[0],
              let output = samples.floatChannelData?[0] else { return false }
        let count = min(buffer.frameLength, samples.frameCapacity - samples.frameLength)
        output.advanced(by: Int(samples.frameLength)).update(from: input, count: Int(count))
        samples.frameLength += count
        return count > 0 && samples.frameLength == count
    }

    func finish() -> Data? {
        lock.lock()
        sealed = true
        lock.unlock()
        guard samples.frameLength >= samples.frameCapacity * 96 / 100 else { return nil }
        let result: AVAudioPCMBuffer
        if samples.format.sampleRate == 48000 {
            result = samples
        } else {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
                  let converter = AVAudioConverter(from: samples.format, to: format),
                  let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity:
                    AVAudioFrameCount(ceil(Double(samples.frameLength) * 48000 / samples.format.sampleRate)) + 256)
            else { return nil }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: converted, error: &error) { [samples] _, state in
                guard !supplied else { state.pointee = .endOfStream; return nil }
                supplied = true
                state.pointee = .haveData
                return samples
            }
            guard status != .error, error == nil, converted.frameLength > 0 else { return nil }
            result = converted
        }
        guard let data = result.floatChannelData?[0] else { return nil }
        return Data(bytes: data, count: Int(result.frameLength) * MemoryLayout<Float>.size)
    }
}

// Owned exclusively by PlaybackSession.audioQueue. Never store mic audio on disk.
private final class RoomRecording: @unchecked Sendable {
    private let session = AVAudioSession.sharedInstance()
    private let engine = AVAudioEngine()
    private var samples: RoomSamples?
    private var player: AVAudioPlayerNode?
    private let category: AVAudioSession.Category
    private let mode: AVAudioSession.Mode
    private let policy: AVAudioSession.RouteSharingPolicy
    private let options: AVAudioSession.CategoryOptions

    init() {
        category = session.category
        mode = session.mode
        policy = session.routeSharingPolicy
        options = session.categoryOptions
    }

    enum Failure: Error { case unavailable, route }

    func start(duration: Int, sweep: Data?, forMac: Bool, ready: @escaping @Sendable () -> Void) throws {
        if forMac {
            try session.setCategory(.record, mode: .measurement)
        } else {
            try session.setCategory(.playAndRecord, mode: .measurement, policy: .default, options: [.defaultToSpeaker])
        }
        try session.setActive(true)
        if forMac, let mic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try session.setPreferredInput(mic)
        }
        let route = session.currentRoute
        guard forMac || (route.outputs.count == 1 && route.outputs.first?.portType == .builtInSpeaker),
              route.inputs.first?.portType == .builtInMic else { throw Failure.route }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.commonFormat == .pcmFormatFloat32, !format.isInterleaved,
              let samples = RoomSamples(rate: format.sampleRate, milliseconds: duration) else {
            throw Failure.unavailable
        }
        self.samples = samples
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
            if samples.append(buffer) && forMac { ready() }
        }
        if let sweep {
            guard sweep.count == 312000 * MemoryLayout<Float>.size,
                  let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
                  let signal = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 312000),
                  let pointer = signal.floatChannelData?[0] else { throw Failure.unavailable }
            signal.frameLength = signal.frameCapacity
            _ = sweep.copyBytes(to: UnsafeMutableBufferPointer(start: pointer, count: Int(signal.frameLength)))
            let player = AVAudioPlayerNode()
            player.volume = 0.6
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            player.scheduleBuffer(signal, completionHandler: nil)
            self.player = player
        }
        try engine.start()
        player?.play()
    }

    func stop(restoreActive: Bool, interrupted: Bool) throws -> Data? {
        player?.stop()
        engine.stop()
        if samples != nil { engine.inputNode.removeTap(onBus: 0) }
        if session.category == .record { try? session.setPreferredInput(nil) }
        if !restoreActive && !interrupted {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        try session.setCategory(category, mode: mode, policy: policy, options: options)
        if restoreActive && !interrupted { try session.setActive(true) }
        return samples?.finish()
    }
}

@MainActor
final class RoomMicrophone: NSObject {
    private let channel: FlutterMethodChannel
    private unowned let playback: PlaybackSession
    private var activeID: UUID?
    private var stopping = false
    private var forMac = false
    private var recording: RoomRecording?
    private var reply: FlutterResult?
    private var cancellations: [FlutterResult] = []
    private let session = AVAudioSession.sharedInstance()
    private let routeChanged: () -> Void

    init(messenger: FlutterBinaryMessenger, playback: PlaybackSession, routeChanged: @escaping () -> Void) {
        channel = FlutterMethodChannel(name: "sonara/room_capture", binaryMessenger: messenger)
        self.playback = playback
        self.routeChanged = routeChanged
        super.init()
        channel.setMethodCallHandler { [weak self] call, reply in
            guard let self else { reply(FlutterMethodNotImplemented); return }
            self.handle(call, reply)
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(route), name: AVAudioSession.routeChangeNotification, object: session)
        for name in [AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification,
                     UIApplication.didEnterBackgroundNotification] {
            center.addObserver(self, selector: #selector(interrupt), name: name, object: nil)
        }
    }

    private var externalOutput: Bool {
        session.currentRoute.outputs.contains { $0.portType != .builtInSpeaker }
    }

    @objc nonisolated private func route(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in self?.checkRoute() }
    }

    private func checkRoute() {
        if !forMac && externalOutput { finish(error: "speaker_required") }
        if forMac && session.currentRoute.inputs.contains(where: { $0.portType != .builtInMic }) {
            finish(error: "interrupted")
        }
        routeChanged()
    }

    @objc nonisolated private func interrupt(_ note: Notification) {
        let reason = note.name == UIApplication.didEnterBackgroundNotification ? "background" : "interrupted"
        DispatchQueue.main.async { [weak self] in self?.finish(error: reason) }
    }

    private func handle(_ call: FlutterMethodCall, _ reply: @escaping FlutterResult) {
        let foreground = UIApplication.shared.applicationState == .active
        let allowed = AVAudioApplication.shared.recordPermission == .granted
        switch call.method {
        case "hasPermission": reply(foreground && allowed && !externalOutput)
        case "requestPermission":
            guard foreground else { reply(false); return }
            Task {
                let granted = await AVAudioApplication.requestRecordPermission()
                // The system dialog may finish just before the scene is active.
                if granted {
                    for _ in 0..<20 {
                        guard UIApplication.shared.applicationState == .inactive else { break }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
                reply(granted && UIApplication.shared.applicationState == .active)
            }
        case "isHeadphoneConnected": reply(externalOutput)
        case "probe":
            reply(["available": session.isInputAvailable && !externalOutput,
                   "isLosslessRaw": false, "sampleRateHz": 48000, "bitDepth": 32,
                   "headphoneConnected": externalOutput])
        case "cancel":
            guard activeID != nil else { reply(nil); return }
            cancellations.append(reply)
            finish(error: "cancelled")
        case "recordRawPcm":
            guard allowed else { reply(["ok": false, "error": "permission_denied"]); return }
            guard foreground else { reply(["ok": false, "error": "background"]); return }
            guard activeID == nil, let args = call.arguments as? [String: Any],
                  let duration = args["durationMs"] as? Int, (1000...8000).contains(duration) else {
                reply(["ok": false, "error": "capture_failed"])
                return
            }
            let sweep = (args["sweep"] as? FlutterStandardTypedData)?.data
            let requestID = args["requestId"] as? Int
            guard requestID != nil || !externalOutput else { reply(["ok": false, "error": "speaker_required"]); return }
            forMac = requestID != nil
            let id = UUID()
            activeID = id
            self.reply = reply
            let recording = RoomRecording()
            self.recording = recording
            playback.audioQueue.async { [self] in
                do {
                    try recording.start(duration: duration, sweep: sweep, forMac: requestID != nil) { [weak self] in
                        DispatchQueue.main.async {
                            guard let self, let requestID, self.activeID == id, !self.stopping else { return }
                            self.channel.invokeMethod("captureReady", arguments: requestID)
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(duration + 120)) {
                        guard self.activeID == id else { return }
                        self.finish(error: nil)
                    }
                } catch {
                    let reason = error as? RoomRecording.Failure == .route ? "speaker_required" : "capture_failed"
                    DispatchQueue.main.async {
                        guard self.activeID == id else { return }
                        self.finish(error: reason)
                    }
                }
            }
        default: reply(FlutterMethodNotImplemented)
        }
    }

    private func finish(error: String?) {
        guard let recording, let reply, !stopping else { return }
        stopping = true
        let restoreActive = playback.active
        playback.audioQueue.async {
            let samples: Data?
            do {
                samples = try recording.stop(restoreActive: restoreActive, interrupted: error == "interrupted")
            } catch {
                samples = nil
            }
            DispatchQueue.main.async {
                self.activeID = nil
                self.forMac = false
                self.recording = nil
                self.reply = nil
                self.stopping = false
                let cancellations = self.cancellations
                self.cancellations = []
                defer { cancellations.forEach { $0(nil) } }
                if let samples, error == nil, cancellations.isEmpty {
                    reply(["ok": true, "samples": FlutterStandardTypedData(bytes: samples),
                           "sampleRateHz": 48000, "bitDepth": 32, "isLosslessRaw": false])
                } else {
                    reply(["ok": false, "error": error ?? "capture_failed"])
                }
            }
        }
    }
}
