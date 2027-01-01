import SwiftUI

/// Keep the native focus halo inside the scrolling viewport. Apply the
/// material to the background alone so it never clips an enlarged row.
private struct SettingsPanel: ViewModifier {
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceTransparency) var opaque
    let width: CGFloat
    let height: CGFloat

    func body(content: Content) -> some View {
        let panel = RoundedRectangle(cornerRadius: 44, style: .continuous)
        content
            .contentMargins(.vertical, 30, for: .scrollContent)
            .scrollClipDisabled()
            .padding(.horizontal, 44)
            .frame(width: width, height: height)
            .clipped()
            .background {
                panel.fill(.ultraThinMaterial)
                    .overlay(panel.fill((scheme == .dark ? Color.black : Color.white)
                        .opacity(opaque ? 1 : 0.14)))
                    .overlay(panel.strokeBorder(.primary.opacity(0.10), lineWidth: 1))
                    .allowsHitTesting(false)
            }
    }
}

extension View {
    func settingsPanel(width: CGFloat, height: CGFloat = 820) -> some View {
        modifier(SettingsPanel(width: width, height: height))
    }
}

/// Native list sections use the same inset and contrast on all panels.
struct PanelHeader: View {
    let title: LocalizedStringKey
    let insetTop: Bool

    init(_ title: LocalizedStringKey, insetTop: Bool = false) {
        self.title = title
        self.insetTop = insetTop
    }

    var body: some View {
        Text(title)
            .font(.callout.weight(.medium))
            .foregroundStyle(Color.primary.opacity(0.7))
            .padding(.top, insetTop ? 12 : 0)
            .padding(.bottom, 12)
    }
}

struct SettingsView: View {
    @AppStorage("rawPush") private var rawPush = false
    @ObservedObject var player: TVPlayer
    @ObservedObject var room: ListeningRoom
    @AppStorage("skipSeconds") private var skipSeconds = 10

    var body: some View {
        NavigationStack {
            HStack(spacing: 100) {
                VStack(alignment: .leading, spacing: 26) {
                    Text("设置").font(.largeTitle.bold())
                    Label(room.output, systemImage: "speaker.wave.2")
                        .foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(width: 520, alignment: .leading)

                List {
                    Section {
                        NavigationLink {
                            ListeningRoomView(player: player, room: room, session: player.calibration)
                        } label: {
                            HStack(spacing: 18) {
                                Image(systemName: "hifispeaker.2").accessibilityHidden(true)
                                Text("房间声学").fixedSize()
                                Spacer(minLength: 0)
                                Text(room.summary).foregroundStyle(.secondary)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                        .accessibilityIdentifier("roomSettings")
                    } header: { PanelHeader("音频") }
                    Section {
                        Toggle("自动播放下一首", isOn: $player.playNext)
                            .accessibilityIdentifier("autoNext")
                        Picker("前进和后退时长", selection: $skipSeconds) {
                            ForEach([10, 15, 30], id: \.self) { value in
                                Text("\(value) 秒").tag(value)
                            }
                        }
                        .pickerStyle(.navigationLink)
                        .accessibilityIdentifier("skipPicker")
                        Toggle("优先接收原始音频（重连生效）", isOn: $rawPush)
                        Toggle("预加载下一首", isOn: $player.preloadNext)
                            .accessibilityIdentifier("preloadNext")
                    } header: { PanelHeader("播放", insetTop: true) }
                    Section {
                        LabeledContent("Sonara 实验版", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    } header: { PanelHeader("关于", insetTop: true) }
                }
                .settingsPanel(width: 940, height: 730)
            }
            .onExitCommand(perform: player.backFromRoot)
        }
    }
}
