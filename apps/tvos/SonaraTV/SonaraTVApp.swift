import SwiftUI
import CoreText

// The desktop font instances share a PostScript name. Load the exact face
// from each file instead of looking it up by name.
enum TVType {
    static func face(_ name: String) -> CGFont? {
        guard let url = Bundle.main.url(forResource:name,withExtension:"ttf"),
              let provider = CGDataProvider(url:url as CFURL) else { return nil }
        return CGFont(provider)
    }
    static let wide = face("ArchivoExpanded-900")
    static let sub = face("ArchivoExpanded-700")
    static let artist = face("Archivo-600")
    static func font(_ face: CGFont?, _ size: CGFloat) -> Font {
        guard let face else { return .system(size:size,weight:.bold) }
        return Font(CTFontCreateWithGraphicsFont(face,size,nil,nil))
    }
}

@main
struct SonaraTVApp: App {
    @StateObject private var player = TVPlayer()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup(content: {
            TabView(selection: Binding<TVPlayer.Tab>(get: { player.tab }, set: { player.selectTab($0) })) {
                NowPlaying(player: player)
                    .tabItem { Label("正在播放", systemImage: "play.circle") }.tag(TVPlayer.Tab.player)
                PlayQueue(player: player, connect: player.connect)
                    .tabItem { Label("播放队列", systemImage: "list.bullet") }.tag(TVPlayer.Tab.queue)
                ConnectView(player: player, client: player.connect)
                    .tabItem { Label("连接", systemImage: "laptopcomputer.and.iphone") }.tag(TVPlayer.Tab.connect)
                SettingsView(player: player, room: player.room)
                    .tabItem { Label("设置", systemImage: "gearshape") }.tag(TVPlayer.Tab.settings)
            }
            .onExitCommand(perform: player.tab == .queue || player.playbackOrigin != nil ? { player.backFromRoot() } : nil)
            .onAppear { player.connect.startConnections() }
            .onPlayPauseCommand { player.toggle() }
            .onChange(of: phase) { _, value in
                if value == .active { player.setForeground(true) }
                if value == .background { player.setForeground(false) }
            }
            .alert("Sonara", isPresented: Binding(get: { player.alert != nil }, set: { if !$0 { player.alert = nil } })) {
                Button("好", role: .cancel) {}
            } message: { Text(player.alert ?? "") }
        })
    }
}

func timestamp(_ seconds: Double) -> String {
    let n = Int(max(0, seconds))
    return n >= 3600 ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
                     : String(format: "%d:%02d", n / 60, n % 60)
}

extension View {
    /// Keep focus motion, contrast and the pressed state under tvOS control.
    @ViewBuilder func playbackButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(tvOS 26.0, *) {
            if prominent { buttonStyle(.glassProminent) }
            else { buttonStyle(.glass) }
        } else {
            buttonStyle(.bordered)
        }
        #else
        buttonStyle(.bordered)
        #endif
    }
}

struct NowPlaying: View {
    @ObservedObject var player: TVPlayer
    @AppStorage("skipSeconds") private var skipSeconds = 10
    @Namespace private var controls
    @AppStorage("showTVLyrics") private var showLyrics = false

    var body: some View {
        VStack(spacing: 40) {
            ZStack {
                if showLyrics {
                    VStack(alignment:.leading,spacing:10) {
                        heading
                        Capsule().fill(.white.opacity(0.35)).frame(width:72,height:4).padding(.top,16)
                        TVLyricsPanel(player:player).id(player.current?.id)
                    }
                    .frame(width:980,height:660,alignment:.topLeading)
                    .frame(maxWidth:.infinity,alignment:.leading)
                    .transition(.opacity)
                }
                VStack(spacing:22) {
                    Group {
                        if let artwork = player.artwork {
                            Image(uiImage:artwork).resizable().scaledToFill()
                        } else {
                            Image(systemName:"music.note").font(.system(size:170))
                                .frame(maxWidth:.infinity,maxHeight:.infinity).background(.thinMaterial)
                        }
                    }
                    .frame(width:showLyrics ? 620 : 530,height:showLyrics ? 620 : 530)
                    .clipShape(RoundedRectangle(cornerRadius:34,style:.continuous))
                    .shadow(color:.black.opacity(0.34),radius:38,y:25)
                    .rotationEffect(.degrees(showLyrics ? 6 : 0))
                    .accessibilityHidden(true)
                    if !showLyrics { heading.multilineTextAlignment(.center) }
                }
                .offset(x:showLyrics ? 635 : 0)
            }
            .frame(width:1700,height:670)
            .animation(.easeInOut(duration:0.38),value:showLyrics)
            HStack(spacing: 16) {
                if player.loading == nil {
                    key(showLyrics ? "关闭歌词" : "显示歌词", showLyrics ? "chevron.down" : "text.quote") { showLyrics.toggle() }
                        .accessibilityIdentifier("toggleLyrics")
                }
                ZStack(alignment:.leading) {
                    Rectangle().fill(.white.opacity(0.18))
                        .frame(width:650 * min(1,max(0,player.position/max(0.001,player.duration))))
                    HStack {
                        Text(timestamp(player.position)).accessibilityIdentifier("elapsed")
                        Spacer()
                        if player.buffering {
                            Label("正在缓冲", systemImage: "hourglass")
                                .accessibilityIdentifier("buffering")
                        } else if player.current != nil && player.bufferedFraction > 0 && player.bufferedFraction < 1 {
                            Text("已缓冲 \(Int(player.bufferedFraction * 100))%")
                                .accessibilityIdentifier("buffered")
                        }
                        Spacer()
                        Text(timestamp(player.duration))
                    }
                    .monospacedDigit().font(.system(size:24,weight:.semibold)).padding(.horizontal,30)
                }
                .frame(width:650,height:88).clipShape(Capsule())
                .background(.thinMaterial,in:Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.16)))
                if player.loading != nil {
                    HStack {
                        ProgressView()
                        Text(player.loadingStatus).lineLimit(1)
                        Spacer()
                        Button("取消") { player.cancelLoad() }
                    }
                } else {
                    HStack(spacing: 12) {
                        if player.queue != nil {
                            key("上一首", "backward.end.fill") { player.previous() }
                        }
                        key("后退 \(skipSeconds) 秒", "gobackward.\(skipSeconds)") { player.seek(player.position - Double(skipSeconds)) }
                        key(player.playing ? "暂停" : "播放", player.playing ? "pause.fill" : "play.fill", big: true) {
                            player.toggle()
                        }
                        .accessibilityIdentifier("playPause")
                        .prefersDefaultFocus(true, in: controls)
                        key("前进 \(skipSeconds) 秒", "goforward.\(skipSeconds)") { player.seek(player.position + Double(skipSeconds)) }
                        if player.queue != nil {
                            key("下一首", "forward.end.fill") { player.next() }.disabled(!player.nextAvailable)
                        }
                    }
                    .buttonBorderShape(.circle)
                    .padding(.horizontal,10).frame(height:88)
                    .background(.thinMaterial,in:Capsule())
                    .focusScope(controls)
                    key(player.repeatOne ? "关闭单曲循环" : "单曲循环", player.repeatOne ? "repeat.1" : "repeat") {
                        player.repeatOne.toggle()
                    }
                    .tint(player.repeatOne ? .purple : .white)
                    key("播放队列", "list.bullet") { player.selectTab(.queue) }
                    key("连接设备", "laptopcomputer.and.iphone") { player.selectTab(.connect) }
                }
            }
            .buttonBorderShape(.circle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if let artwork = player.artwork {
                GeometryReader { proxy in
                    Image(uiImage: artwork).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped().scaleEffect(1.2).blur(radius: 115)
                        .overlay(.black.opacity(0.48))
                }
                .ignoresSafeArea().allowsHitTesting(false)
            }
        }
    }

    private var heading: some View {
        VStack(alignment:showLyrics ? .leading : .center,spacing:8) {
            Text(player.title).font(TVType.font(TVType.wide,42)).minimumScaleFactor(0.65)
            Text(player.subtitle).font(TVType.font(TVType.artist,25)).foregroundStyle(.secondary)
        }.lineLimit(1).frame(maxWidth:980,alignment:showLyrics ? .leading : .center)
    }

    private func key(_ name: String, _ symbol: String, big: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size:big ? 36 : 28,weight:.semibold))
                .frame(width: big ? 62 : 46, height: big ? 62 : 46)
        }
        .accessibilityLabel(name)
        .playbackButton(prominent: big)
    }
}

struct PlayQueue: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var connect: ConnectClient

    var body: some View {
        HStack(spacing: 90) {
            VStack(alignment: .leading, spacing: 28) {
                Text("播放队列").font(.largeTitle.bold())
                if let queue = player.queue {
                    Text("第 \(player.index + 1) 首，共 \(queue.tracks.count) 首")
                    if queue.pluginCount > 0 {
                        Label("\(queue.pluginCount) 首来自插件", systemImage: "puzzlepiece.extension")
                    }
                    Text(connect.deviceName ?? "Sonara Connect").foregroundStyle(.secondary)
                    if !player.queueAvailable {
                        Text(player.bufferedFraction == 1
                             ? "当前歌曲仍可播放。请重新接力队列以切换歌曲。"
                             : "请重新连接来源设备并接力队列。").font(.caption)
                    }
                } else {
                    Text("连接手机或电脑上的 Sonara，接力播放队列或从共享插件点歌。")
                        .foregroundStyle(.secondary)
                }
                Button { player.showConnection() } label: {
                    Label(connect.isConnected ? "管理连接" : "连接设备", systemImage: "laptopcomputer.and.iphone")
                }
                .playbackButton()
                if player.loading != nil {
                    ProgressView(player.loadingStatus)
                    Button("取消接收") { player.cancelLoad() }
                }
            }
            .frame(width: 530, alignment: .leading)
            List {
                if let queue = player.queue {
                    Section {
                        ForEach(Array(queue.tracks.enumerated()), id: \.element.id) { i, track in
                            Button { player.select(i) } label: {
                                HStack(spacing: 30) {
                                    if i == player.index {
                                        Image(systemName: player.playing ? "waveform" : "pause.fill").frame(width: 60)
                                    } else { Text("\(i + 1)").frame(width: 60) }
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(track.title).lineLimit(1)
                                        if !track.artist.isEmpty { Text(track.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                    }
                                    Spacer()
                                    if player.preloadingIndex == i {
                                        ProgressView().accessibilityLabel("正在预加载")
                                    } else if player.preloadedIndex == i {
                                        Label("已预载", systemImage: "checkmark.circle")
                                            .font(.caption).foregroundStyle(.secondary).fixedSize()
                                    }
                                    if !track.isLocal {
                                        Image(systemName: track.direct != nil ? "bolt.horizontal" : "puzzlepiece.extension")
                                            .accessibilityLabel(track.sourceLabel + (track.direct != nil ? " · 电视直连" : ""))
                                    }
                                    if track.duration > 0 { Text(timestamp(track.duration)).monospacedDigit() }
                                }
                            }.disabled(!player.queueAvailable && player.index != i)
                        }
                    } header: { PanelHeader("来自 Sonara Connect") }
                }
                Section {
                    Button {
                        if player.queue == nil { player.play(); player.showPlayback() }
                        else { player.useDemo(autoplay: true) }
                    } label: {
                        HStack(spacing: 24) {
                            if let artwork = UIImage(named: "AfterTheTide") {
                                Image(uiImage: artwork).renderingMode(.original).resizable()
                                    .frame(width: 70, height: 70).clipShape(RoundedRectangle(cornerRadius: 8))
                                    .accessibilityHidden(true)
                            }
                            Text("潮汐之后")
                            Spacer()
                            Text("0:48").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                } header: { PanelHeader("内置试听") }
            }
            .settingsPanel(width: 970)
        }
    }
}

struct TVLyrics {
    struct Line: Identifiable {
        let id: Int
        let time: Double
        var text: String
        var cues: [Cue] = []
        var translation = ""
    }
    private(set) var lines: [Line] = []
    private(set) var timed = false

    private init() {}
    struct Cue {
        let start, end: Double
        let text: String
    }

    // Match the source text without losing spaces, punctuation or joined emoji.
    static func cues(_ text: String, words: [ConnectJSON], start: Double, end: Double) -> [Cue] {
        var result = [Cue]()
        var cursor = text.startIndex
        for word in words.prefix(512) {
            guard let label = (word["text"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
                  !label.isEmpty, let a = word["start"] as? Int, let b = word["end"] as? Int,
                  a >= 0, b > a, b <= 86400000,
                  let range = text.range(of:label, options:.caseInsensitive, range:cursor..<text.endIndex) else { continue }
            let t = Double(a)/1000
            if cursor < range.lowerBound {
                result.append(Cue(start:t,end:t,text:String(text[cursor..<range.lowerBound])))
            }
            result.append(Cue(start:t,end:Double(b)/1000,text:String(text[range])))
            cursor = range.upperBound
        }
        if result.isEmpty, end > start {
            let unit = (end-start)/Double(max(1,text.count))
            return text.enumerated().map { Cue(start:start+Double($0.offset)*unit,
                end:start+Double($0.offset+1)*unit,text:String($0.element)) }
        }
        if cursor < text.endIndex, let last = result.last {
            result.append(Cue(start:last.end,end:last.end,text:String(text[cursor...])))
        }
        return result
    }

    init(plugin: ConnectJSON) {
        guard let rows = plugin["lines"] as? [ConnectJSON], !rows.isEmpty else {
            self.init(plugin["lrc"] as? String ?? "", structured:false)
            mergeTranslation(plugin["translation"] as? String)
            return
        }
        var timing = [Int:ConnectJSON]()
        let text = rows.prefix(4000).compactMap { row -> String? in
            let words = (row["words"] as? [ConnectJSON])?.compactMap { $0["text"] as? String }.joined()
            let label = (row["text"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? words ?? ""
            guard let ms = row["start"] as? Int, (0...86400000).contains(ms) else { return label }
            if timing[ms] == nil { timing[ms] = row }
            return String(format: "[%d:%02d.%03d]", ms / 60000, ms / 1000 % 60, ms % 1000) + label
        }.joined(separator: "\n")
        self.init(text, structured:false)
        for i in lines.indices {
            let line = lines[i]
            let item = !timed && i < rows.count ? rows[i] : timing[Int((line.time*1000).rounded())]
            guard let row = item else { continue }
            if let sub = (row["translation"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
               sub != line.text { lines[i].translation = sub }
            let words = row["words"] as? [ConnectJSON] ?? []
            let end = Double(row["end"] as? Int ?? 0)/1000
            if !words.isEmpty || end > line.time {
                lines[i].cues = Self.cues(line.text, words:words, start:line.time, end:end)
                timed = true
            }
        }
        mergeTranslation(plugin["translation"] as? String)
    }

    private mutating func mergeTranslation(_ raw: String?) {
        guard let raw, !raw.isEmpty, !lines.isEmpty else { return }
        let other = TVLyrics(raw,structured:false)
        var used = Set<Int>()
        for sub in other.lines {
            let target: Int
            if other.timed || raw.hasPrefix("[00:00") {
                let left = index(at:sub.time)
                guard let closest = [left,left+1].filter({ lines.indices.contains($0) }).min(by:{
                    abs(lines[$0].time-sub.time) < abs(lines[$1].time-sub.time)
                }), abs(lines[closest].time-sub.time) <= 0.35 else { continue }
                target = closest
            } else {
                guard other.lines.count == lines.count else { continue }
                target = sub.id
            }
            guard used.insert(target).inserted, lines[target].translation.isEmpty,
                  sub.text != lines[target].text else { continue }
            lines[target].translation = sub.text
        }
    }

    init(_ raw: String, structured: Bool = true) {
        self.init()
        guard raw.utf8.count <= 1 << 20 else { return }
        if structured, raw.first == "{", let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? ConnectJSON,
           object["lines"] is [ConnectJSON] {
            self = TVLyrics(plugin:object)
            return
        }
        var entries: [(Int,String)] = []
        var plain: [String] = []
        var offset = 0
        for row in raw.replacingOccurrences(of:"\u{feff}",with:"").split(whereSeparator: { $0.isNewline }).prefix(4000) {
            var text = row.prefix(2048).trimmingCharacters(in:.whitespaces)
            var stamps: [Int] = []
            while text.first == "[", let end = text.firstIndex(of:"]"), stamps.count < 32 {
                let tag = text[text.index(after:text.startIndex)..<end]
                text = String(text[text.index(after:end)...]).trimmingCharacters(in:.whitespaces)
                let fields = tag.split(separator:":")
                guard fields.count == 2 else { continue }
                if fields[0].lowercased() == "offset", let value = Int(fields[1]), (-60000...60000).contains(value) {
                    offset = value
                } else if let m = Int(fields[0]), (0...1440).contains(m),
                          let s = Double(fields[1]), (0..<60).contains(s) {
                    stamps.append(m * 60000 + Int((s * 1000).rounded()))
                }
            }
            guard !text.isEmpty, !text.lowercased().hasPrefix("lyrics source:") else { continue }
            if stamps.isEmpty { plain.append(text) }
            for stamp in stamps where entries.count < 4000 { entries.append((stamp,text)) }
        }
        timed = Set(entries.map { $0.0 }).count > 1 || (entries.first?.0 ?? 0) > 0
        if !timed {
            let all = entries.isEmpty ? plain : entries.map { $0.1 }
            lines = all.enumerated().map { Line(id:$0.offset,time:0,text:$0.element) }
            return
        }
        for (ms, text) in entries.sorted(by: { $0.0 < $1.0 }) {
            let time = Double(ms - offset) / 1000
            if let last = lines.last, last.time == time {
                if last.text != text && !last.text.contains("\n") { lines[last.id].text += "\n" + text }
            } else { lines.append(Line(id:lines.count, time:time, text:text)) }
        }
        for i in lines.indices {
            let line = lines[i]
            let end = i+1 < lines.count ? min(lines[i+1].time,line.time+8) : line.time+4
            lines[i].cues = Self.cues(line.text, words:[], start:line.time, end:end)
        }
    }

    static func glow(_ progress: Double, reduceMotion: Bool) -> Double {
        if progress <= 0 { return 0 }
        if progress >= 1 { return 0.45 }
        return reduceMotion ? 0.75 : 0.55 + 0.45 * sin(.pi * progress)
    }

    func index(at position: Double) -> Int {
        var low = 0, high = lines.count
        while low < high {
            let mid = (low + high) / 2
            if lines[mid].time <= position { low = mid + 1 } else { high = mid }
        }
        return low - 1
    }
}

private struct TVLyricsPanel: View {
    @ObservedObject var player: TVPlayer
    @State private var lyrics = TVLyrics("")
    @State private var fetching = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Keep the mask and foreground in the same paragraph layout, including
    // pending glyphs, so both layers wrap and scale at exactly the same point.
    private func highlight(_ line: TVLyrics.Line, _ time: Double) -> some View {
        var ink = AttributedString()
        var mask = AttributedString()
        func append(_ text: String, _ amount: Double, _ factor: Double) {
            var part = AttributedString(text)
            part.foregroundColor = .white.opacity(0.42 + 0.58 * amount)
            ink += part
            part.foregroundColor = .white.opacity(amount * factor)
            mask += part
        }
        for cue in line.cues {
            let progress = min(1,max(0,(time-cue.start)/max(0.001,cue.end-cue.start)))
            let factor = TVLyrics.glow(progress, reduceMotion:reduceMotion)
            if progress == 0 || progress == 1 || cue.text.count == 1 {
                append(cue.text,progress,factor)
            } else {
                let edge = progress * Double(cue.text.count)
                for (i,c) in cue.text.enumerated() {
                    append(String(c),min(1,max(0,edge-Double(i))),factor)
                }
            }
        }
        // Match desktop KaraokeLyricText's default radius 16 and intensity 0.70.
        let glow = Text(mask).accessibilityHidden(true)
        return ZStack(alignment:.leading) {
            glow.blur(radius:7.2).opacity(0.78 * 0.70)
            glow.blur(radius:2.88).opacity(0.68 * 0.70)
            Text(ink)
        }
    }
    var body: some View {
        let index = lyrics.index(at: player.position)
        Group {
            if fetching { ProgressView("正在读取歌词") }
            else if lyrics.lines.isEmpty {
                Text(player.current == nil ? "纯音乐" : "暂无歌词")
                    .font(.system(size:60,weight:.bold)).shadow(color:.white.opacity(0.38),radius:18)
                    .frame(maxWidth:.infinity,alignment:.leading).accessibilityIdentifier("lyricsEmpty")
            } else if lyrics.timed {
                ZStack {
                    ForEach(lyrics.lines[max(0,index-2)..<min(lyrics.lines.count,index+3)]) { line in
                        let active = line.id == index
                        VStack(alignment:.leading,spacing:9) {
                            Group {
                                if active && !line.cues.isEmpty {
                                    TimelineView(.animation(minimumInterval:1.0/30,paused:!player.playing || player.buffering)) { _ in
                                        highlight(line, player.lyricPosition)
                                    }
                                } else { Text(line.text) }
                            }
                            .font(TVType.font(TVType.wide,active ? 46 : 36))
                            .minimumScaleFactor(0.58).lineLimit(3)
                            .foregroundStyle(.white.opacity(active ? 1 : 0.48))
                            if !line.translation.isEmpty {
                                Text(line.translation).font(TVType.font(TVType.sub,active ? 30 : 24))
                                    .foregroundStyle(.white.opacity(active ? 0.85 : 0.42))
                                    .lineLimit(2).minimumScaleFactor(0.7).layoutPriority(1)
                            }
                        }
                        .frame(maxWidth:.infinity, minHeight:166, maxHeight:166, alignment:.leading)
                        .offset(y:CGFloat(line.id - index) * 178)
                    }
                }
                .animation(.easeInOut(duration:0.28), value:index)
                .padding(.trailing,24)
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:22) {
                        ForEach(lyrics.lines) { line in
                            VStack(alignment:.leading,spacing:8) {
                                Text(line.text).font(TVType.font(TVType.wide,36))
                                if !line.translation.isEmpty {
                                    Text(line.translation).font(TVType.font(TVType.sub,26)).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }.padding(32)
                }.frame(height:480)
            }
        }
        .frame(width:980,height:510)
        .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.white,location:0.2),.init(color:.white,location:0.8),.init(color:.clear,location:1)],startPoint:.top,endPoint:.bottom))
        .task {
            defer { fetching = false }
            guard let track = player.current else { return }
            if let value = try? await player.connect.lyrics(track, localPlugin:player.queue?.localPlugin == true),
               !Task.isCancelled { lyrics = value }
        }
    }
}
