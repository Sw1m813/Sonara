import AVFAudio
import Combine
import Foundation

struct AudioOutput {
    let uid: String
    let port: AVAudioSession.Port
    let name: String
    var id: String { port.rawValue + "." + uid }
    var isSpeaker: Bool {
        !uid.isEmpty && [.HDMI, .lineOut, .airPlay, .builtInSpeaker].contains(port)
    }

    static var current: [AudioOutput] {
        AVAudioSession.sharedInstance().currentRoute.outputs.map {
            AudioOutput(uid: $0.uid, port: $0.portType,
                        name: $0.portType == .builtInSpeaker ? "扬声器" : $0.portName)
        }
    }
}

@MainActor
final class ListeningRoom: ObservableObject {
    @Published private(set) var routeID = ""
    @Published private(set) var output = "系统输出"
    @Published private(set) var bypass = true
    @Published private(set) var plan = RoomSettings().plan
    @Published var settings = RoomSettings() {
        didSet {
            if !loading, !routeID.isEmpty, let data = try? JSONEncoder().encode(settings) {
                defaults.set(data, forKey: key)
            }
            plan = settings.plan
            apply?(plan, bypass)
        }
    }

    var apply: ((RoomPlan, Bool) -> Void)?
    var active: Bool { !bypass && plan.isActive }
    var summary: String {
        if bypass { return "当前输出已旁路" }
        if !active { return "已关闭" }
        return (settings.measurement == nil ? settings.placement.title : "听音位置校准") + " · " + settings.tone.title
    }
    private var loading = false
    private var key: String { "room.v1." + routeID }
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refresh()
    }

    /// Opt in per speaker route. Headphones, Bluetooth of uncertain type and
    /// simultaneous outputs always get unfiltered playback.
    func refresh(_ ports: [AudioOutput] = AudioOutput.current) {
        let single = ports.count == 1 ? ports.first : nil
        let next = single?.id ?? ""
        let name = ports.map(\.name).joined(separator: " + ")
        output = name.isEmpty ? "系统输出" : name
        bypass = single?.isSpeaker != true
        if next != routeID {
            routeID = next
            loading = true
            settings = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(RoomSettings.self, from: $0) }
                ?? RoomSettings()
            loading = false
        } else {
            apply?(plan, bypass)
        }
    }

    func toggle() {
        guard !bypass else { return }
        settings.enabled.toggle()
        if settings.enabled && settings.strength == 0 { settings.strength = 0.85 }
    }
}
