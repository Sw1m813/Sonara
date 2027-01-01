// SPDX-License-Identifier: GPL-3.0-or-later
import SwiftUI

struct ScanToConnect: View {
    @ObservedObject var player: TVPlayer
    @ObservedObject var client: ConnectClient
    @StateObject private var qr = ConnectQR()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var task: Task<Void, Never>?
    @State private var revision: Int?
    @State private var failure: String?
    private var active: Bool { scenePhase == .active && player.tab == .connect }

    var body: some View {
        HStack(spacing: 106) {
            VStack(spacing: 28) {
                if let image = qr.image {
                    Image(decorative: image, scale: 1)
                        .interpolation(.none).resizable().scaledToFit()
                        .frame(width: 490, height: 490)
                        .padding(52)
                        .background(.white, in: RoundedRectangle(cornerRadius: 38, style: .continuous))
                        .privacySensitive()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Sonara 电视配对二维码")
                        .accessibilityIdentifier("tvPairingCode")
                    Text("每 2 分钟自动更新").font(.callout).foregroundStyle(.secondary)
                } else if let source = qr.source {
                    Image(systemName: "iphone").font(.system(size: 132, weight: .light))
                    Text(source.name).font(.title2.bold()).lineLimit(2)
                    Text(source.address.host).font(.body.monospaced()).foregroundStyle(.secondary)
                } else if qr.error != nil || failure != nil {
                    Image(systemName: "qrcode.viewfinder").font(.system(size: 168, weight: .light))
                } else {
                    ProgressView(task == nil ? "正在生成二维码" : "正在连接 iPhone")
                }
            }
            .frame(width: 620)
            VStack(alignment: .leading, spacing: 30) {
                Text(qr.source == nil ? "用 iPhone 扫码连接" : "确认连接此设备？")
                    .font(.largeTitle.bold())
                if let message = failure ?? qr.error {
                    Text(message).foregroundStyle(.secondary)
                } else if let source = qr.source {
                    Text("确认后，这台手机将作为音乐来源。请让手机上的 Sonara 保持在前台。")
                    Text("设备指纹  " + stride(from: 0, to: 16, by: 4)
                        .map { String(source.invitation.pin.dropFirst($0).prefix(4)) }
                        .joined(separator: ":").uppercased())
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                    Button("确认连接") { confirm(source) }
                        .playbackButton(prominent: true)
                        .accessibilityIdentifier("approveTVSource")
                } else if task == nil {
                    Text("将 iPhone 和 Apple TV 接入同一局域网。")
                    Text("在 iPhone 的 Sonara 中打开「设置 → Connect」，选择「配对设备 → 扫描配对码」。")
                    Text("扫描左侧二维码，在手机上点「确认配对」，然后在这里确认。")
                        .foregroundStyle(.secondary)
                    if qr.addresses.count > 1 {
                        Picker("电视地址", selection: Binding(get: { qr.host }, set: { qr.start(on: $0) })) {
                            ForEach(qr.addresses, id: \.self) { address in Text(address).tag(address) }
                        }
                    } else if qr.image != nil {
                        Label(qr.host, systemImage: "appletv").font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 32) {
                    if task == nil {
                        Button(qr.source == nil ? "刷新二维码" : "重新扫码", systemImage: "arrow.clockwise") {
                            refresh()
                        }.playbackButton().accessibilityIdentifier("refreshTVCode")
                    }
                    Button("返回") { dismiss() }.playbackButton().accessibilityIdentifier("cancelTVCode")
                }
            }
            .frame(width: 848, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { if active { refresh() } }
        .onChange(of: active) { _, visible in
            if visible { refresh() } else { close() }
        }
        .onDisappear { close() }
    }

    private func refresh() {
        guard active else { return }
        failure = nil
        qr.start(on: qr.host)
    }

    private func confirm(_ source: QRSource) {
        guard active, task == nil, qr.source != nil else { return }
        revision = client.pairingRevision
        qr.stop()
        task = Task { @MainActor in
            guard !Task.isCancelled else { return }
            do { try await client.pair(scanned: source) }
            catch {
                guard !Task.isCancelled, revision == client.pairingRevision else { return }
                failure = error.localizedDescription
                task = nil
            }
        }
    }

    private func close() {
        qr.stop()
        // Registration pops this page before Connect has finished opening
        // the WebSocket. A successful registration must outlive the page.
        if task != nil && revision == client.pairingRevision {
            task?.cancel()
            client.cancelPairing()
        }
        task = nil
        revision = nil
    }
}
