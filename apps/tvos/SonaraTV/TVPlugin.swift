// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import SwiftUI
import CoreImage.CIFilterBuiltins

/// A plugin installed on the television. Modern packages carry every ES module
/// (the Apple Music plugin is a multi-file bundle); older senders only carried
/// the entry source and are still accepted.
struct InstalledPlugins: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var client: ConnectClient
    @Environment(\.dismiss) private var dismiss
    @State private var removing: TVPlugin?
    var body: some View {
        HStack(spacing: 70) {
            VStack(alignment: .leading, spacing: 26) {
                Text("电视插件").font(.largeTitle.bold())
                Text("先连接手机或电脑，再到来源设备的 Sonara 设置 → Connect，选择已安装的插件或发送完整 ZIP。")
                Text("插件和电视登录保留。断开后清除同步账号，恢复电视账号。")
                    .foregroundStyle(.secondary)
                Text(client.status).foregroundStyle(.secondary)
            }.frame(width: 600, alignment: .leading)
            List {
                if client.installedPlugins.isEmpty { Text("尚未安装插件") }
                ForEach(client.installedPlugins) { item in
                    NavigationLink {
                        if let source = item.relay {
                            PluginSearch(player:player,client:client,source:source)
                        } else if item.requiresSource {
                            SharedPlugins(player:player,client:client)
                        } else {
                            TVPluginSongs(player: player, client: client, plugin: item).id(ObjectIdentifier(item))
                        }
                    } label: { Text(item.name + "  ·  " + item.version + (item.relay != nil || item.requiresSource ? "  ·  接力" : (item.sessionOnly ? "  ·  同步中" : ""))) }
                    .accessibilityIdentifier("tvPlugin-" + item.id)
                    if item.sessionOnly && item.relay == nil {
                        Button((item.supportsSignIn || item.credentialSetting ? "切换到电视登录 · " : "切换到电视账号 · ") + item.name) { client.useTVAccount(item) }
                    } else if !item.sessionOnly && !item.requiresSource {
                        if item.supportsSignIn {
                            NavigationLink("登录 · " + item.name) { TVLoginView(plugin: item) }
                        }
                        if item.credentialSetting {
                            NavigationLink("登录设置 · " + item.name) {
                                TVPluginSettingsView(client:client, plugin:item)
                            }
                        }
                    }
                    Button("卸载“\(item.name)”", role: .destructive) { removing = item }
                }
                Button("返回连接") { dismiss() }
            }.settingsPanel(width: 860, height: 740)
        }
        .confirmationDialog("从电视卸载插件？", isPresented: Binding(get: { removing != nil },
            set: { if !$0 { removing = nil } }), titleVisibility: .visible, presenting: removing) { plugin in
            Button("卸载", role: .destructive) { client.removePlugin(plugin) }
            Button("取消", role: .cancel) {}
        }
    }
}

private struct TVPluginSongs: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var client: ConnectClient
    let plugin: TVPlugin
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var songs: [TVPlugin.Song] = []
    @State private var busy = false
    @State private var loadingTitle = ""
    @State private var message = ""
    @State private var work: Task<Void, Never>?

    private func run(_ song: TVPlugin.Song? = nil) {
        work?.cancel()
        busy = true
        message = ""
        loadingTitle = song?.title ?? ""
        work = Task {
            do {
                if let song {
                    let queue = try await plugin.queue(for: song)
                    try Task.checkCancellation()
                    guard plugin.valid else { return }
                    player.playPlugin(queue)
                } else {
                    let found = try await plugin.search(query)
                    try Task.checkCancellation()
                    guard plugin.valid else { return }
                    songs = found
                    message = songs.isEmpty ? (query.trimmingCharacters(in: .whitespaces).isEmpty
                        ? "输入歌曲或歌手后选择“搜索”。" : "没有结果，请换个关键词。") : ""
                }
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
            if !Task.isCancelled { busy = false; loadingTitle = "" }
        }
    }

    var body: some View {
        HStack(spacing: 70) {
            VStack(alignment: .leading, spacing: 24) {
                Text(plugin.name).font(.largeTitle.bold())
                Text("在此 Apple TV 上运行").foregroundStyle(.secondary)
                TextField("歌曲或歌手", text: $query)
                    .autocorrectionDisabled().submitLabel(.done)
                    .onSubmit { searchFocused = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .accessibilityIdentifier("pluginQuery")
                HStack(spacing: 20) {
                    Button("搜索") { run() }
                        .focused($searchFocused)
                        .disabled(busy || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("pluginSearch")
                    NavigationLink("插件设置") { TVPluginSettingsView(client: client, plugin: plugin) }
                        .accessibilityIdentifier("pluginSettings")
                }
                if busy || player.loading != nil {
                    HStack(spacing: 14) {
                        ProgressView()
                        if !loadingTitle.isEmpty { Text("正在准备《\(loadingTitle)》…") }
                    }
                }
                Text(message).foregroundStyle(.secondary)
            }.frame(width: 540)
            List(songs) { song in
                Button { run(song) } label: {
                    VStack(alignment: .leading) {
                        Text(song.title)
                        Text(song.artist).foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("pluginSong-" + song.id)
            }.settingsPanel(width: 940, height: 740)
        }
        .onChange(of: client.installedPlugins.map(ObjectIdentifier.init)) {
            if !plugin.valid { work?.cancel(); songs = []; query = ""; message = "连接已结束" }
        }

        .onDisappear { work?.cancel(); busy = false; loadingTitle = "" }
    }
}

/// Settings are scoped to this connection.
private struct TVPluginSettingsView: View {
    @ObservedObject var client: ConnectClient
    let plugin: TVPlugin
    @State private var values: [String: String] = [:]
    @State private var note = ""
    @State private var loaded = false

    private func binding(_ key: String) -> Binding<String> {
        Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
    }

    private func save() {
        do {
            try plugin.saveSettings(values)
            note = "已保存。"
        } catch {
            note = error.localizedDescription
        }
    }

    private func cycle(_ definition: TVPlugin.SettingDefinition) {
        guard definition.options.count > 1 else { return }
        let current = values[definition.key] ?? definition.defaultValue
        let index = definition.options.firstIndex { $0.value == current } ?? -1
        values[definition.key] = definition.options[(index + 1) % definition.options.count].value
        save()
    }

    var body: some View {
        HStack(spacing: 70) {
            VStack(alignment: .leading, spacing: 24) {
                Text("插件设置").font(.largeTitle.bold())
                Text(plugin.name).foregroundStyle(.secondary)
                Text(plugin.sessionOnly ? "同步设置仅本次有效。要保留登录，请切换到电视账号。" : "设置保存在电视本机。")
                    .foregroundStyle(.secondary)
                Button("保存") { save() }
                Text(note).foregroundStyle(.secondary)
            }.frame(width: 540)
            List {
                if plugin.settingDefinitions.isEmpty { Text("此插件没有可配置的设置。") }
                ForEach(plugin.settingDefinitions) { definition in
                    VStack(alignment: .leading, spacing: 10) {
                        switch definition.type {
                        case "select":
                            Button {
                                cycle(definition)
                            } label: {
                                let current = values[definition.key] ?? definition.defaultValue
                                let label = definition.options.first { $0.value == current }?.label ?? current
                                Text("\(definition.label)：\(label)")
                            }
                        case "boolean":
                            Button {
                                let current = values[definition.key] ?? definition.defaultValue
                                values[definition.key] = current == "true" ? "false" : "true"
                                save()
                            } label: {
                                let current = values[definition.key] ?? definition.defaultValue
                                Text("\(definition.label)：\(current == "true" ? "开" : "关")")
                            }
                        default:
                            Text(definition.label).font(.callout).foregroundStyle(.secondary)
                            if definition.type == "password" || definition.key.range(of: "cookie|token|password", options: .caseInsensitive) != nil {
                                SecureField(definition.label, text: binding(definition.key))
                            } else {
                                TextField(definition.label, text: binding(definition.key))
                            }
                        }
                        if !definition.help.isEmpty {
                            Text(definition.help).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }.settingsPanel(width: 940, height: 740)
        }
        .onChange(of: client.installedPlugins.map(ObjectIdentifier.init)) {
            if !plugin.valid { values = [:]; note = "连接已结束" }
        }
        .onAppear {
            if !loaded && plugin.valid {
                values = plugin.mergedSettings()
                loaded = true
            }
        }
    }
}

private struct TVLoginView: View {
    let plugin: TVPlugin
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = TVLoginPrompt()
    @State private var note = "正在等待插件登录…"
    @State private var image: CGImage?
    @State private var finished = false
    @State private var success = false
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 28) {
            Text(plugin.name + " · 电视登录").font(.title)
            if let image {
                Image(decorative: image, scale: 1).interpolation(.none)
                    .resizable().frame(width: 420, height: 420).padding(35).background(.white)
            }
            Text(note).lineLimit(4)
            if finished && !success && plugin.valid {
                Button("重新登录") {
                    prompt = TVLoginPrompt()
                    note = "正在等待插件登录…"
                    finished = false
                    attempt += 1
                }
            }
            Button(finished ? "返回" : "取消") { prompt.cancel(); dismiss() }
        }
        .onDisappear { prompt.cancel() }
        .task(id: attempt) {
            var previous = ""
            while !finished && prompt.active && plugin.valid {
                let (text, qr) = prompt.value
                note = text
                if qr != previous {
                    previous = qr
                    let filter = CIFilter.qrCodeGenerator()
                    filter.message = Data(qr.utf8)
                    image = qr.isEmpty ? nil : filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
                }
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
            }
        }
        .task(id: attempt) {
            guard !plugin.sessionOnly else { return }
            do {
                let result = try await plugin.invoke("signIn", login:prompt)
                success = result["ok"] as? Bool == true
                note = success ? "已在电视上登录。" : "登录未完成。"
            } catch {
                note = TVLoginPrompt.failureMessage(error)
            }
            finished = true
            image = nil
            prompt.cancel()
        }
    }
}
