import AVFoundation
import AVKit
import SwiftUI

/// The system handles device discovery and consent. Selecting a microphone
/// does not start a capture. Present this inside a SwiftUI fullScreenCover.
struct CalibrationPicker: UIViewControllerRepresentable {
    let session: CalibrationSession
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(owner: self) }

    func makeUIViewController(context: Context) -> AVContinuityDevicePickerViewController {
        let picker = AVContinuityDevicePickerViewController()
        picker.modalPresentationStyle = .fullScreen
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: AVContinuityDevicePickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, @preconcurrency AVContinuityDevicePickerViewControllerDelegate {
        private let owner: CalibrationPicker
        init(owner: CalibrationPicker) { self.owner = owner }

        func continuityDevicePicker(_ pickerViewController: AVContinuityDevicePickerViewController,
                                    didConnect device: AVContinuityDevice) {
            owner.session.select(device)
            owner.dismiss()
        }

        func continuityDevicePickerDidCancel(_ pickerViewController: AVContinuityDevicePickerViewController) {
            owner.dismiss()
        }
    }
}

@MainActor
final class CalibrationSession: ObservableObject {
    @Published private(set) var deviceName: String?
    @Published private(set) var running = false
    @Published private(set) var status = ""
    @Published private(set) var result: RoomMeasurement?
    var supported: Bool { AVContinuityDevicePickerViewController.isSupported }

    private var device: AVContinuityDevice?
    private var observation: NSKeyValueObservation?
    private var task: Task<Void, Never>?
    private var activeEngine: AVAudioEngine?
    private let audio = AVAudioSession.sharedInstance()

    fileprivate func select(_ device: AVContinuityDevice) {
        guard !running else { return }
        guard device.isConnected else {
            status = CalibrationFailure.microphone.rawValue
            return
        }
        self.device = device
        deviceName = device.audioSessionInputs.first?.portName ?? "互通麦克风"
        status = "将设备放在听音位置，测量期间保持安静。"
        observation = device.observe(\.isConnected, options: [.new]) { [weak self] observed, _ in
            guard !observed.isConnected else { return }
            Task { @MainActor in
                guard let self, self.device === observed else { return }
                self.disconnect()
                self.status = CalibrationFailure.microphone.rawValue
            }
        }
    }

    func disconnect() {
        cancel()
        observation = nil
        device = nil
        deviceName = nil
        status = ""
    }

    func clearResult() {
        result = nil
        if !running { status = "" }
    }

    func cancel() {
        guard running else { return }
        task?.cancel()
        activeEngine?.stop()
        status = "已取消测量。"
    }

    /// The caller stops music playback before entering this method.
    func start() {
        guard !running else { return }
        guard supported, let device, device.isConnected else {
            status = CalibrationFailure.microphone.rawValue
            return
        }
        running = true
        result = nil
        status = "正在准备互通麦克风…"
        task = Task {
            defer {
                task = nil
                running = false
            }
            do {
                try Task.checkCancellation()
                guard await AVAudioApplication.requestRecordPermission() else {
                    throw CalibrationFailure.permission
                }
                // The permission alert may dismiss just before the app becomes active.
                for _ in 0..<20 where UIApplication.shared.applicationState == .inactive {
                    try await Task.sleep(for: .milliseconds(100))
                }
                try Task.checkCancellation()
                guard UIApplication.shared.applicationState == .active else {
                    throw CalibrationFailure.interrupted
                }
                let output = try outputUID()
                let (sweep, samples) = try await capture(device, output: output)
                try Task.checkCancellation()
                status = "正在分析听音位置的频响…"
                let measured = try await Task.detached(priority: .userInitiated) {
                    try sweep.analyze(samples)
                }.value
                try Task.checkCancellation()
                guard try outputUID() == output else { throw CalibrationFailure.route }
                result = measured
                status = "测量完成，确认后应用。"
            } catch {
                if !Task.isCancelled { status = error.localizedDescription }
            }
        }
    }

    /// Restrict test signals to a single, unchanged speaker route.
    private func outputUID() throws -> String {
        let outputs = AudioOutput.current
        guard outputs.count == 1, let port = outputs.first, port.isSpeaker else {
            throw CalibrationFailure.route
        }
        return port.id
    }

    private func microphone(_ device: AVContinuityDevice) async throws -> String {
        for _ in 0..<30 {
            try Task.checkCancellation()
            guard device.isConnected else { throw CalibrationFailure.microphone }
            let ports = device.audioSessionInputs.map(\.uid)
            if let port = audio.availableInputs?.first(where: {
                $0.portType == .continuityMicrophone && ports.contains($0.uid)
            }) {
                if audio.currentRoute.inputs.first?.uid == port.uid { return port.uid }
                if audio.preferredInput?.uid != port.uid { try audio.setPreferredInput(port) }
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CalibrationFailure.microphone
    }

    // The async scheduleBuffer waits until the signal has been consumed.
    // Queue synchronously so the user can cancel throughout playback.
    private func play(_ signal: AVAudioPCMBuffer, on player: AVAudioPlayerNode) throws {
        player.scheduleBuffer(signal, completionHandler: nil)
        try player.startPlayback()
    }

    private func capture(_ device: AVContinuityDevice, output: String) async throws -> (CalibrationSweep, [Float]) {
        defer { AudioSession.deactivate(afterMeasurement: true) }
        try await AudioSession.activate(measuring: true, airPlay: audio.currentRoute.outputs.first?.portType == .airPlay)
        let input = try await microphone(device)
        func checkRoute() throws {
            try Task.checkCancellation()
            guard device.isConnected, try outputUID() == output,
                  audio.currentRoute.inputs.first?.uid == input else { throw CalibrationFailure.route }
            guard UIApplication.shared.applicationState == .active else { throw CalibrationFailure.interrupted }
        }
        try checkRoute()

        let engine = AVAudioEngine()
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        let rate = format.sampleRate
        guard format.channelCount > 0, format.commonFormat == .pcmFormatFloat32,
              !format.isInterleaved else { throw CalibrationFailure.format }
        let sweep = try CalibrationSweep(sampleRate: rate)
        let frameCount = AVAudioFrameCount(sweep.signal.count)
        guard let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else { throw CalibrationFailure.format }
        buffer.frameLength = frameCount
        sweep.signal.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: $0.count) }

        let player = AVAudioPlayerNode()
        engine.attach(player)
        try engine.link(player, to: engine.mainMixerNode, format: mono)
        let recording = CalibrationBuffer(capacity: Int(rate * 10))
        try recording.install(on: node, format: format)
        activeEngine = engine
        defer {
            player.stop()
            engine.stop()
            node.removeTap(onBus: 0)
            activeEngine = nil
        }
        try engine.start()
        status = "正在测量背景声…"
        // Do not play any tones until the chosen microphone supplies samples.
        for _ in 0..<30 where !recording.started {
            try checkRoute()
            try await Task.sleep(for: .milliseconds(100))
        }
        guard recording.started, engine.isRunning else { throw CalibrationFailure.microphone }
        try checkRoute()
        try play(buffer, on: player)
        for tick in 0..<90 {
            try await Task.sleep(for: .milliseconds(100))
            try checkRoute()
            guard engine.isRunning else { throw CalibrationFailure.interrupted }
            if tick == 14 { status = "正在播放测试音，请保持安静…" }
            if tick == 69 { status = "正在等待互通麦克风返回数据…" }
        }
        return (sweep, try recording.finish())
    }
}

/// A bounded mono capture. The tap runs off the main thread. The lock protects
/// just the preallocated storage and sample timeline, never DSP or file I/O.
private final class CalibrationBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var nextSample: AVAudioFramePosition?
    private var lostFrames = false
    private var finished = false
    private let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        samples.reserveCapacity(capacity)
    }

    var started: Bool { lock.withLock { !samples.isEmpty } }

    private func append(_ pointer: UnsafePointer<Float>, count: Int, time: AVAudioTime) {
        lock.withLock {
            guard !finished else { return }
            if time.isSampleTimeValid {
                if let nextSample, nextSample != time.sampleTime { lostFrames = true }
                nextSample = time.sampleTime + Int64(count)
            }
            let n = min(count, capacity - samples.count)
            samples.append(contentsOf: UnsafeBufferPointer(start: pointer, count: n))
        }
    }

    func install(on node: AVAudioInputNode, format: AVAudioFormat) throws {
        #if compiler(>=6.4)
        if #available(tvOS 27, *) {
            try node.installAudioTap(onBus: 0, bufferSize: 2048, format: format) { buffer, time in
                guard case .float(let channel) = buffer.channelData(0) else { return }
                channel.withUnsafeBufferPointer {
                    if let data = $0.baseAddress {
                        self.append(data, count: min(buffer.frameLength, $0.count), time: time)
                    }
                }
            }
            return
        }
        #endif
        node.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, time in
            guard let data = buffer.floatChannelData?[0] else { return }
            self.append(data, count: Int(buffer.frameLength), time: time)
        }
    }

    func finish() throws -> [Float] {
        try lock.withLock {
            finished = true
            guard !lostFrames, !samples.isEmpty else { throw CalibrationFailure.dropped }
            let result = samples
            samples.removeAll()
            return result
        }
    }
}
