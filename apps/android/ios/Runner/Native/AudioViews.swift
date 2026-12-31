import AVFoundation
import SwiftUI

struct AudioSettings: View {
    @Environment(SonaraStore.self) private var store
    @State private var draft: Double?
    @State private var signal = false

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    EqualizerView()
                } label: {
                    LabeledContent {
                        Text(store.audio.eq ? presetName(store.audio.preset) : "Off".localized)
                    } label: { Label("Equalizer", systemImage: "slider.vertical.3") }
                }
                .accessibilityIdentifier("audio.eq")
                Picker("ReplayGain", selection: Binding(get: { store.audio.gain }, set: { store.choose("gain", $0) })) {
                    Text("Off").tag("off")
                    Text("Track").tag("track")
                    Text("Album").tag("album")
                    Text("Smart").tag("smart")
                }
                .accessibilityIdentifier("audio.gain")
            } footer: {
                Text("Smart mode uses album gain for an album played in order and track gain for other queues.")
            }
            .disabled(store.audio.bypass)
            Section {
                Toggle("Bypass Audio Effects", isOn: Binding(get: { store.audio.bypass }, set: { store.set("bypass", $0) }))
                    .accessibilityIdentifier("audio.bypass")
            } footer: {
                Text("Bypass disables the equalizer and ReplayGain. The system and the output device still control audio conversion.")
            }
            Section {
                let ceiling = max(0.1, min(1, draft ?? store.audio.ceiling))
                VStack {
                    LabeledContent("Volume Limit", value: ceiling.formatted(.percent.precision(.fractionLength(0))))
                    Slider(value: Binding(get: { ceiling }, set: { draft = $0 }),
                           in: 0.1...1, step: 0.05) {
                        Text("Volume Limit")
                    } onEditingChanged: { editing in
                        if !editing, let draft { store.set("ceiling", draft); self.draft = nil }
                    }.accessibilityIdentifier("audio.limit")
                }
            } footer: {
                Text("This limit applies to Sonara’s playback volume. It does not change the system volume.")
            }
            Section {
                NavigationLink { RoomSettings() } label: {
                    Label("Room Acoustics", systemImage: "waveform.and.mic")
                }.accessibilityIdentifier("audio.room")
                NavigationLink { SignalPathView() } label: {
                    Label("Signal Path", systemImage: "waveform.path.ecg")
                }.accessibilityIdentifier("audio.signal")
                LabeledContent("Audio Output") { RoutePicker().frame(width: 46, height: 40) }
            }
        }
        .navigationTitle("Audio Settings")
    }
}

private func presetName(_ id: String) -> String {
    switch id {
    case "flat": "Flat".localized
    case "pop": "Pop".localized
    case "rock": "Rock".localized
    case "vocal": "Vocal".localized
    case "bassBoost": "Bass Boost".localized
    case "trebleBoost": "Treble Boost".localized
    case "classical": "Classical".localized
    case "jazz": "Jazz".localized
    case "electronic": "Electronic".localized
    default: "Custom".localized
    }
}

private struct EqualizerView: View {
    @Environment(SonaraStore.self) private var store
    @State private var name = ""
    @State private var saving = false
    private let names = ["flat", "pop", "rock", "vocal", "bassBoost", "trebleBoost", "classical", "jazz", "electronic", "custom"]
    private let bands = ["31 Hz", "62 Hz", "125 Hz", "250 Hz", "500 Hz",
                         "1 kHz", "2 kHz", "4 kHz", "8 kHz", "16 kHz"]

    var body: some View {
        Form {
            Section {
                Toggle("Equalizer", isOn: Binding(get: { store.audio.eq }, set: { store.set("eq", $0) }))
                    .accessibilityIdentifier("eq.toggle")
                Picker("Preset", selection: Binding(get: { store.audio.preset }, set: { store.choose("preset", $0) })) {
                    ForEach(names, id: \.self) { name in Text(presetName(name)).tag(name) }
                }.accessibilityIdentifier("eq.preset")
                GainSlider(title: "Preamp".localized, value: store.audio.preamp, limits: -12...0) {
                    store.set("preamp", $0)
                }.accessibilityIdentifier("eq.preamp")
            }
            Section("Frequency Bands") {
                ForEach(0..<min(bands.count, store.audio.bands.count), id: \.self) { i in
                    GainSlider(title: bands[i], value: store.audio.bands[i]) { db in
                        store.command("band", ["index": i, "value": db])
                    }.accessibilityIdentifier("eq.band.\(i)")
                }
                Button("Reset Equalizer") {
                    store.choose("preset", "flat")
                    store.set("preamp", 0.0)
                }
            }
            Section("My Presets") {
                ForEach(store.audio.presets) { preset in
                    Button { store.choose("usePreset", preset.id) } label: {
                        HStack {
                            Text(verbatim: preset.name)
                            Spacer()
                            if store.audio.preset == "custom" && preset.gains == store.audio.bands &&
                                preset.preampDb == store.audio.preamp {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { store.choose("deletePreset", preset.id) }
                    }
                }
                Button("Save Preset", systemImage: "plus") { name = ""; saving = true }
            }
        }
        .navigationTitle("Equalizer")
        .alert("Save Preset", isPresented: $saving) {
            TextField("Preset Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.choose("savePreset", name.trimmed) }.disabled(name.trimmed.isEmpty)
        }
    }
}

private struct GainSlider: View {
    let title: String
    let value: Double
    var limits: ClosedRange<Double> = -12...12
    var commit: (Double) -> Void
    @State private var draft: Double?

    var body: some View {
        let current = draft ?? value
        HStack(spacing: 10) {
            Text(verbatim: title).font(.subheadline.monospacedDigit()).frame(minWidth: 56, alignment: .leading)
            Slider(value: Binding(get: { current }, set: { draft = $0 }), in: limits, step: 0.5) {
                Text(verbatim: title)
            } onEditingChanged: { editing in
                if !editing, let draft { commit(draft); self.draft = nil }
            }.accessibilityValue(Text(verbatim: String(format: "%+.1f dB", current)))
            Text(verbatim: String(format: "%+.1f", current)).monospacedDigit()
                .font(.subheadline).foregroundStyle(.secondary).frame(minWidth: 46, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .contextMenu { Button("Reset") { commit(0) } }
    }
}

struct SignalPathView: View {
    @Environment(SonaraStore.self) private var store
    @State private var path: SignalPath?
    @State private var error: String?
    @State private var reload = 0

    var body: some View {
        Group {
            if let error {
                LoadFailure(detail: error) { reload += 1 }
            } else if let path {
                Form {
                    Section("Source") {
                        if let song = store.player.track { SongLabel(song: song) }
                        LabeledContent("Source", value: path.source == "Local" ? "On This Device".localized : path.source)
                        if !path.codec.isEmpty { LabeledContent("Codec", value: path.codec.uppercased()) }
                        if path.sampleRate > 0 { LabeledContent("Sample Rate", value: "\(path.sampleRate) Hz") }
                        if path.depth > 0 { LabeledContent("Bit Depth", value: "\(path.depth) bit") }
                        if path.channels > 0 { LabeledContent("Channels", value: String(path.channels)) }
                        if path.bitrate > 0 { LabeledContent("Bit Rate", value: "\(path.bitrate) kbps") }
                    }
                    Section("Processing") {
                        LabeledContent("Equalizer", value: path.eq ? "On".localized : "Off".localized)
                        LabeledContent("ReplayGain", value: path.gain ? "On".localized : "Off".localized)
                        LabeledContent("Playback Volume", value: "\(path.volume)%")
                    }
                    Section("Audio Output") {
                        let session = AVAudioSession.sharedInstance()
                        let route = session.currentRoute.outputs.map(\.portName).joined(separator: ", ")
                        if !route.isEmpty { LabeledContent("Device", value: route) }
                        if !path.format.isEmpty { LabeledContent("Format", value: path.format) }
                        if path.outputRate > 0 { LabeledContent("Output Rate", value: "\(path.outputRate) Hz") }
                        if session.sampleRate > 0 { LabeledContent("System Sample Rate", value: "\(Int(session.sampleRate)) Hz") }
                        if !path.driver.isEmpty { LabeledContent("Driver", value: path.driver) }
                    }
                }
            } else { ProgressView() }
        }
        .navigationTitle("Signal Path").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") { reload += 1 }
        }
        .task(id: "\(reload)/\(store.player.track?.id ?? "")") {
            error = nil
            do { path = try await store.fetch(SignalPath.self, "signal") }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct SleepView: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var custom = 45

    var body: some View {
        List {
            if store.player.sleepEnabled {
                Section {
                    if store.player.sleepAfterTrack {
                        Label("After This Song", systemImage: "moon.fill")
                    } else if let time = store.player.sleepAt {
                        let date = Date(timeIntervalSince1970: Double(time) / 1000)
                        LabeledContent("Time Remaining") {
                            Text(date, style: .timer).monospacedDigit().fixedSize()
                        }
                    }
                    Button("Cancel Timer", role: .destructive) { choose(0) }
                }
            }
            Section {
                Button("After This Song", systemImage: "music.note") { choose(-1) }
                    .disabled(!store.hasPlayer)
                ForEach([10, 15, 30, 60, 90], id: \.self) { value in
                    Button { choose(value) } label: {
                        Label(Duration.seconds(value * 60).formatted(.units(allowed: [.minutes], width: .wide)),
                              systemImage: "moon")
                    }.accessibilityIdentifier("sleep.\(value)")
                }
            }
            Section {
                Stepper(value: $custom, in: 1...720, step: 1) {
                    Text(Duration.seconds(custom * 60).formatted(.units(allowed: [.minutes], width: .wide)))
                }
                Button("Start Timer", systemImage: "timer") { choose(custom) }
            }
        }
        .navigationTitle("Sleep Timer")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choose(_ minutes: Int) {
        store.set("sleep", minutes)
        dismiss()
    }
}

struct AudioPreferences: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.colorScheme) private var scheme
    let wide: Bool
    @State private var draft: Double?

    private var modes: [(String, String)] {
        [("off", "Off".localized), ("track", "Track".localized), ("album", "Album".localized), ("smart", "Smart".localized)]
    }

    var body: some View {
        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 24)) :
            AnyLayout(VStackLayout(alignment: .leading, spacing: 28))
        layout {
            VStack(alignment: .leading, spacing: 28) {
                SonaraSection("Playback") {
                    OptionLine(title: "ReplayGain") {
                        let gain = store.audio.gain
                        SonaraChoice(title: "ReplayGain", value: modes.first { $0.0 == gain }?.1 ?? gain) {
                            Picker("ReplayGain", selection: Binding(get: { gain }, set: { store.choose("gain", $0) })) {
                                ForEach(modes, id: \.0) { id, title in Text(verbatim: title).tag(id) }
                            }.pickerStyle(.inline)
                        }.accessibilityIdentifier("audio.gain")
                    }
                }
                EqualizerCard()
            }
            .disabled(store.audio.bypass)
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 28) {
                SonaraSection("Audio Output") {
                    NavigationLink { RoomSettings() } label: {
                        OptionLine(title: "Room Acoustics") {
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.sonaraFaint)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("audio.room")
                    Divider()
                    OptionLine(title: "Signal Path") {
                        NavigationLink { SignalPathView() } label: {
                            Label("Signal Path", systemImage: "waveform.path.ecg")
                        }.buttonStyle(.glass).accessibilityIdentifier("audio.signal")
                    }
                    Divider()
                    Toggle("Bypass Audio Effects", isOn: Binding(get: { store.audio.bypass }, set: { store.set("bypass", $0) }))
                        .frame(minHeight: 60).accessibilityIdentifier("audio.bypass")
                    Divider()
                    let ceiling = max(0.1, min(1, draft ?? store.audio.ceiling))
                    VStack {
                        LabeledContent("Volume Limit", value: ceiling.formatted(.percent.precision(.fractionLength(0))))
                        Slider(value: Binding(get: { ceiling }, set: { draft = $0 }),
                               in: 0.1...1, step: 0.05) {
                            Text("Volume Limit")
                        } onEditingChanged: { editing in
                            if !editing, let draft { store.set("ceiling", draft); self.draft = nil }
                        }.accessibilityIdentifier("audio.limit")
                    }.padding(.vertical, 12)
                    Divider()
                    OptionLine(title: "Audio Output") { RoutePicker().frame(width: 46, height: 44) }
                }
                SonaraSection("Sleep Timer") {
                    NavigationLink { SleepView() } label: {
                        OptionLine(title: "Sleep Timer") {
                            if store.player.sleepAfterTrack { Text("After This Song") }
                            else if let end = store.player.sleepAt {
                                Text(Date(timeIntervalSince1970: Double(end) / 1000), style: .time)
                            } else { Text("Off") }
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.sonaraFaint)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("settings.sleep")
                }
            }.frame(maxWidth: .infinity)
        }
    }
}

private struct EqualizerCard: View {
    @Environment(SonaraStore.self) private var store
    @Environment(\.dynamicTypeSize) private var type
    @State private var name = ""
    @State private var saving = false
    private let presets = ["flat", "pop", "rock", "vocal", "bassBoost", "trebleBoost", "classical", "jazz", "electronic", "custom"]
    private let labels = ["31", "62", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    var body: some View {
        SonaraSection("Equalizer") {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { menu; Spacer(minLength: 0); save; toggle }
                VStack { menu; HStack { save; Spacer(); toggle } }
            }.padding(.vertical, 11)
            Divider()
            if !type.isAccessibilitySize && store.audio.bands.count == 10 {
                GeometryReader { geo in
                    let width = max(21, geo.size.width / 10)
                    HStack(alignment: .center, spacing: 0) {
                        ForEach(labels.indices, id: \.self) { i in
                            EQBand(label: labels[i], value: store.audio.bands[i], index: i, width: width)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(height: 208)
                .dynamicTypeSize(...DynamicTypeSize.large)
                .disabled(!store.audio.eq)
                .padding(.vertical, 8)
                Divider()
            }
            let pre = store.audio.preamp
            Stepper(value: Binding(get: { pre }, set: { store.set("preamp", $0) }), in: -12...0, step: 0.5) {
                HStack {
                    Text("Preamp")
                    Text(verbatim: String(format: "%+.1f dB", pre))
                        .monospacedDigit().foregroundStyle(.sonaraMuted)
                }.font(.sonara(13, .bold))
            }
            .frame(minHeight: 60)
            .accessibilityIdentifier("eq.preamp")
            Divider()
            NavigationLink { EqualizerView() } label: {
                OptionLine(title: "Frequency Bands") {
                    Image(systemName: "slider.horizontal.3")
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.sonaraFaint)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier("audio.eq")
        }
        .alert("Save Preset", isPresented: $saving) {
            TextField("Preset Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { store.choose("savePreset", name.trimmed) }.disabled(name.trimmed.isEmpty)
        }
    }

    private var menu: some View {
        SonaraChoice(title: "Preset", value: presetName(store.audio.preset), width: 170) {
            Picker("Preset", selection: Binding(get: { store.audio.preset }, set: { store.choose("preset", $0) })) {
                ForEach(presets, id: \.self) { tag in Text(verbatim: presetName(tag)).tag(tag) }
            }.pickerStyle(.inline)
            if !store.audio.presets.isEmpty {
                Section("Saved Presets") {
                    ForEach(store.audio.presets) { preset in
                        Button(preset.name) { store.choose("usePreset", preset.id) }
                    }
                }
            }
        }.accessibilityIdentifier("eq.choose")
    }
    private var save: some View {
        Button("Save Preset") { name = ""; saving = true }.buttonStyle(.glass)
            .font(.sonara(13, .bold)).fixedSize()
    }
    private var toggle: some View {
        Toggle("Equalizer", isOn: Binding(get: { store.audio.eq }, set: { store.set("eq", $0) }))
            .labelsHidden().fixedSize().accessibilityIdentifier("eq.power")
    }
}

private struct EQBand: View {
    @Environment(SonaraStore.self) private var store
    let label: String
    let value: Double
    let index: Int
    let width: CGFloat
    @State private var draft: Double?

    var body: some View {
        let display = draft ?? value
        VStack(spacing: 5) {
            Text(verbatim: display.formatted(.number.precision(.fractionLength(0...1))))
                .foregroundStyle(.sonaraMuted).minimumScaleFactor(0.65)
            Slider(value: Binding(get: { display }, set: { draft = $0 }), in: -12...12, step: 0.5) {
                Text(verbatim: label + " Hz")
            } onEditingChanged: { edit in
                if !edit, let draft {
                    store.command("band", ["index": index, "value": draft])
                    self.draft = nil
                }
            }
            .controlSize(.mini)
            .frame(width: 146, height: max(21, width - 2))
            .rotationEffect(.degrees(-90))
            .frame(width: width, height: 150)
            .accessibilityValue(Text(verbatim: String(format: "%+.1f dB", display)))
            .accessibilityIdentifier("eq.column.\(index)")
            Text(verbatim: label).foregroundStyle(.sonaraMuted)
        }
        .lineLimit(1).font(.sonara(11, .bold, relativeTo: .caption1))
        .frame(width: width)
    }
}

struct RoomState: Decodable {
    struct Profile: Identifiable, Decodable {
        let id, name: String
    }
    var enabled = false
    var external = false
    var bypassed = false
    var calibrated = false
    var automatic = false
    var rooms: [Profile] = []
    var active = ""
    var point = 0
    var points = 1
    var phase = ""
    var error = ""
    var macRequest = 0
    var macName = ""
    var macPhase = "idle"
    var macError = ""
    var localBusy: Bool { !phase.isEmpty }
    var macBusy: Bool { ["pending", "capturing", "analyzing"].contains(macPhase) }
}

private struct RoomSettings: View {
    @Environment(SonaraStore.self) private var store
    @State private var points = 1
    @State private var confirmSweep = false
    private var room: RoomState { store.room }
    private var external: Bool { room.external || store.connect.controlling || !store.player.remote.isEmpty }
    private var blocked: Bool { external || store.audio.bypass || room.bypassed }

    var body: some View {
        Form {
            if room.macBusy { macSection }
            Section {
                Toggle("Room Acoustics", isOn: Binding(get: { room.enabled }, set: { store.set("room.enable", $0) }))
                    .disabled(room.macBusy).accessibilityIdentifier("room.enable")
                if room.enabled {
                    Picker("Preset", selection: Binding(get: { room.active }, set: { store.set("room.select", $0) })) {
                        ForEach(room.rooms) { profile in Text(verbatim: profile.name).tag(profile.id) }
                    }.disabled(room.localBusy || room.macBusy)
                    if external {
                        Label("Select the built-in speaker for local calibration.", systemImage: "speaker.slash")
                    } else if store.audio.bypass {
                        LabeledContent("Bypass Audio Effects", value: "On".localized)
                    } else if room.calibrated {
                        Toggle("Original", isOn: Binding(get: { room.bypassed }, set: { store.set("room.bypass", $0) }))
                            .disabled(room.localBusy || room.macBusy)
                    }
                }
            } footer: {
                Text("Calibration uses the microphone briefly in the foreground. Audio is never saved or shared.")
            }
            if room.enabled {
                if room.localBusy { progress } else {
                    localControls.disabled(room.macBusy || blocked)
                }
                if !room.error.isEmpty { errorSection(room.error) }
            }
            if !room.macBusy { macSection }
        }
        .navigationTitle("Room Acoustics")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { store.command("room.route") }
        .confirmationDialog("A sweep will play through the speaker. Set a moderate volume first.",
                            isPresented: $confirmSweep, titleVisibility: .visible) {
            Button("Start Sweep") { store.set("room.sweep", points) }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder private var localControls: some View {
        Section {
            Toggle("Auto-calibrate during playback", isOn: Binding(get: { room.automatic },
                                                                  set: { store.set("room.automatic", $0) }))
                .accessibilityIdentifier("room.automatic")
            Button("Measure with Music", systemImage: "music.note") { store.command("room.music") }
                .disabled(!store.player.playing).accessibilityIdentifier("room.music")
        }
        Section {
            Picker("Measurement Points", selection: $points) {
                Text(verbatim: "1").tag(1)
                Text(verbatim: "3").tag(3)
            }
            Button("Start Sweep", systemImage: "waveform") { confirmSweep = true }
                .accessibilityIdentifier("room.sweep")
            if room.calibrated {
                Label("Calibrated", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("Reset", role: .destructive) { store.command("room.clear") }
            }
        }
    }

    private var progress: some View {
        Section {
            if room.points > 1 && room.point > 0 && room.phase != "sensing_music" {
                ProgressView(value: Double(room.point), total: Double(room.points)) {
                    Text("Measurement Points")
                } currentValueLabel: { Text(verbatim: "\(room.point)/\(room.points)") }
            }
            if room.phase == "next_point" {
                Button("Move to the next position and continue") { store.command("room.next") }
            } else {
                ProgressView("Calibrating…")
            }
            Button("Cancel", role: .cancel) { store.command("room.cancel") }
                .accessibilityIdentifier("room.cancel")
        }
    }

    @ViewBuilder private var macSection: some View {
        Section {
            if !room.macName.isEmpty { Label(room.macName, systemImage: "desktopcomputer") }
            switch room.macPhase {
            case "pending":
                let request = room.macRequest
                Button("Allow Once", systemImage: "mic.fill") { store.set("room.macAccept", request) }
                    .disabled(room.localBusy).accessibilityIdentifier("room.mac.accept")
                Button("Decline", role: .cancel) { store.command("room.macCancel") }
                    .accessibilityIdentifier("room.mac.decline")
            case "capturing", "analyzing":
                ProgressView("Calibrating…")
                Button("Cancel", role: .cancel) { store.command("room.macCancel") }
            case "sent":
                Label("Calibration sent to Mac", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            default:
                Text("Pair in Connect. Request iPhone calibration in Room Acoustics on your Mac, then allow it here.")
            }
        } header: {
            Text("Calibrate a Mac")
        } footer: {
            Text("Place this device at your listening position. Only the measurement curve is sent to the paired Mac.")
        }
        if room.macPhase == "failed" { errorSection(room.macError) }
    }

    private func errorSection(_ error: String) -> some View {
        Section {
            switch error {
            case "permission_denied":
                Text("Allow microphone access in Settings.")
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            case "busy": Text("Pause local playback first.")
            case "speaker_required": Text("Select the built-in speaker for local calibration.")
            case "disconnected", "timeout": Text("Check Connect and try again.")
            default: Text("Measurement failed. Check the volume and try again in a quiet room.")
            }
        }
    }
}
