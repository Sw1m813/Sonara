import Charts
import SwiftUI

struct ListeningRoomView: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var room: ListeningRoom
    @ObservedObject var session: CalibrationSession
    @State private var reset = false
    @State private var placement: RoomPlacement?

    var body: some View {
        HStack(spacing: 80) {
            VStack(alignment: .leading, spacing: 26) {
                Text("房间声学").font(.largeTitle.bold())
                Label(room.output, systemImage: "hifispeaker.2").lineLimit(1)
                Text(room.summary).foregroundStyle(.secondary)
                FrequencyPlot(plan: room.plan, active: room.active)
                if room.bypass {
                    Text("请切换到电视或外接扬声器。耳机和无法识别的输出会自动跳过校正。")
                } else if room.active {
                    Text(String(format: "预衰减 %.1f dB  ·  %d 个滤波器", room.plan.preampDB, room.plan.bands.count))
                        .monospacedDigit()
                } else {
                    Text("开启后可切换摆位与音色。只处理 Sonara 播放的音乐。")
                }
            }
            .font(.body).frame(width: 640, alignment: .leading)
            List {
                Section {
                    Toggle("房间校正", isOn: $room.settings.enabled)
                        .accessibilityIdentifier("roomSwitch")
                    NavigationLink {
                        CalibrationView(player: player, room: room, session: session)
                    } label: {
                        Text(room.settings.measurement == nil ? "用 iPhone 扫频校准" : "查看或重新校准")
                    }
                    .accessibilityIdentifier("calibrate")
                }
                Section {
                    Picker("摆位", selection: Binding(
                        get: { room.settings.placement },
                        set: { chosen in
                            guard chosen != room.settings.placement else { return }
                            if room.settings.measurement == nil { room.settings.placement = chosen }
                            else { placement = chosen }
                        })) {
                        ForEach(RoomPlacement.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("校正强度", selection: $room.settings.strength) {
                        ForEach([25, 50, 75, 85, 100], id: \.self) { amount in
                            Text("\(amount)%").tag(Double(amount) / 100)
                        }
                    }
                    Picker("音色", selection: $room.settings.tone) {
                        ForEach(RoomTone.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } header: { PanelHeader("扬声器") }
                Section {
                    Toggle("减少低音", isOn: $room.settings.reduceBass)
                    Toggle("增强对白", isOn: $room.settings.enhanceDialogue)
                    trim("低音", value: $room.settings.bassTrimDB, range: -6...3)
                    trim("清晰度", value: $room.settings.clarityDB, range: -3...4)
                } header: { PanelHeader("微调") }
                Button("重置当前输出的设置", role: .destructive) { reset = true }
            }
            .pickerStyle(.navigationLink)
            .disabled(room.bypass || session.running)
            .settingsPanel(width: 900)
        }
        .confirmationDialog("重置此输出的所有设置并移除扫频结果？", isPresented: $reset, titleVisibility: .visible) {
            Button("重置", role: .destructive) { room.settings = RoomSettings() }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("更改摆位会移除已保存的扫频结果。", isPresented: Binding(
            get: { placement != nil }, set: { if !$0 { placement = nil } }),
            titleVisibility: .visible, presenting: placement) { target in
            Button("更改摆位", role: .destructive) { room.settings.placement = target }
            Button("取消", role: .cancel) {}
        }
        .id(room.routeID)
        .onChange(of: room.routeID) { _, _ in reset = false; placement = nil }
    }

    private func trim(_ label: String, value: Binding<Double>, range: ClosedRange<Int>) -> some View {
        Picker(label, selection: value) {
            ForEach(Array(range), id: \.self) { n in
                Text(n == 0 ? "0 dB" : String(format: "%+d dB", n)).tag(Double(n))
            }
        }
    }
}

private struct FrequencyPlot: View {
    let plan: RoomPlan
    let active: Bool
    var measurement: RoomMeasurement?

    var body: some View {
        let frequencies = RoomMeasurement.frequencies
        let db = measurement?.curveDB ?? frequencies.map { active ? plan.responseDB(at: $0) : 0 }
        VStack(alignment: .leading, spacing: 14) {
            Text(measurement == nil ? "校正曲线 · dB" : "实测相对频响 · dB")
                .font(.caption).foregroundStyle(.secondary)
            Chart {
                RuleMark(y: .value("基准", 0)).foregroundStyle(.secondary.opacity(0.5))
                ForEach(frequencies.indices, id: \.self) { index in
                    LineMark(x: .value("频率", frequencies[index]), y: .value("增益", db[index]))
                        .lineStyle(.init(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(active || measurement != nil ? Color.cyan : Color.secondary)
                }
            }
            .chartXScale(domain: 20.0...20000.0, type: .log)
            .chartYScale(domain: min(-12, db.min() ?? 0)...max(6, db.max() ?? 0))
            .chartXAxis {
                AxisMarks(values: [50.0, 200, 1000, 5000, 15000]) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let hz = value.as(Double.self) {
                            Text(hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))")
                        }
                    }
                }
            }
            .chartXAxisLabel("Hz")
            .frame(height: 285)
        }
    }
}

private struct CalibrationView: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var room: ListeningRoom
    @ObservedObject var session: CalibrationSession
    @State private var picking = false
    @State private var removing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 100) {
            VStack(alignment: .leading, spacing: 28) {
                Text("扫频校准").font(.largeTitle.bold())
                Label(room.output, systemImage: "speaker.wave.2")
                if let measurement = session.result ?? room.settings.measurement {
                    Text(session.result == nil ? "已保存的校准" : "本次测量，尚未保存").foregroundStyle(.secondary)
                    FrequencyPlot(plan: room.plan, active: false, measurement: measurement)
                    Text(String(format: "信噪比 %.1f dB  ·  %d 个校正频段", measurement.snrDB, measurement.bands.count))
                } else {
                    Text("将 iPhone 或 iPad 放在平时听音乐的位置。把扬声器音量调低，房间保持安静。")
                    Text("开始后音乐会暂停，电视将播放测试音。测量约需 9 秒，录音只在内存中分析。")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 680, alignment: .leading)
            VStack(alignment: .leading, spacing: 30) {
                if !session.status.isEmpty { Text(session.status).foregroundStyle(.secondary) }
                if session.running {
                    ProgressView()
                    Button("取消测量", role: .cancel) { session.cancel() }
                } else if session.result != nil {
                    Button("保存并应用校准") { player.saveMeasurement(); dismiss() }
                        .playbackButton(prominent: true)
                    Button("放弃本次结果", role: .cancel) { session.clearResult() }
                } else {
                    if session.supported && !room.bypass {
                        if let name = session.deviceName {
                            Label(name, systemImage: "mic")
                            Text("请先调低音量，测量期间保持安静。").font(.caption).foregroundStyle(.secondary)
                            Button("播放测试音并开始测量") { player.measure() }
                        }
                        Button(session.deviceName == nil ? "选择 iPhone 或 iPad" : "更换麦克风") { picking = true }
                            .playbackButton()
                    } else {
                        Text("此设备或当前输出不支持互通麦克风校准。仍可使用扬声器预设和音色微调。")
                    }
                    if room.settings.measurement != nil {
                        Button("移除已保存的校准", role: .destructive) { removing = true }
                    }
                    Button("返回") { dismiss() }
                }
            }
            .frame(width: 670, alignment: .leading)
        }
        .fullScreenCover(isPresented: $picking) { CalibrationPicker(session: session) }
        .confirmationDialog("移除校准并恢复扬声器预设？", isPresented: $removing, titleVisibility: .visible) {
            Button("移除", role: .destructive) { room.settings.measurement = nil }
            Button("取消", role: .cancel) {}
        }
        .onDisappear {
            if !picking {
                session.disconnect()
                session.clearResult()
            }
        }
    }
}
