// SPDX-License-Identifier: GPL-3.0-or-later
import Combine
import CoreImage.CIFilterBuiltins
import CryptoKit
import Darwin
import Foundation
import Network

/// The phone remains the Connect server. The television only listens long
/// enough to receive one encrypted v1 invitation from the scanning phone.
struct QRSource {
    let name: String
    let address: ConnectAddress
    let invitation: ConnectInvitation

    init?(_ packet: Data, from host: String, key: SymmetricKey) {
        guard Self.isLAN(host), (29...4124).contains(packet.count),
              let box = try? AES.GCM.SealedBox(combined: packet),
              let data = try? AES.GCM.open(box, using: key, authenticating: Data("SonaraTV/1".utf8)),
              let link = String(data: data, encoding: .utf8),
              let parsed = try? ConnectInvitation(link: link),
              // Never use a different host supplied in a scan to contact a third party.
              let address = parsed.addresses.first(where: { $0.host == host }) else { return nil }
        invitation = parsed
        self.address = address
        name = parsed.name
    }

    static func isLAN(_ host: String) -> Bool {
        guard let ip = IPv4Address(host) else { return false }
        let bytes = ip.rawValue
        return bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1]))
            || (bytes[0] == 192 && bytes[1] == 168)
    }

    static func interfaceAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var result: [String] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let item = pointer.pointee
            guard item.ifa_flags & UInt32(IFF_UP | IFF_RUNNING) == UInt32(IFF_UP | IFF_RUNNING),
                  String(cString: item.ifa_name).hasPrefix("en"),
                  let address = item.ifa_addr, address.pointee.sa_family == AF_INET else { continue }
            var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let host = String(cString: buffer)
            if isLAN(host) && !result.contains(host) { result.append(host) }
        }
        return result
    }
}

@MainActor
final class ConnectQR: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var source: QRSource?
    @Published private(set) var error: String?
    @Published private(set) var addresses: [String] = []
    @Published private(set) var host = ""

    private var listener: NWListener?
    private var key: SymmetricKey?
    private var connections: [NWConnection] = []
    private var timer: Task<Void, Never>?
    private var expires = ContinuousClock.now

    deinit {
        timer?.cancel()
        listener?.cancel()
        for connection in connections { connection.cancel() }
    }

    func stop() {
        timer?.cancel()
        timer = nil
        listener?.cancel()
        listener = nil
        connections.forEach { $0.cancel() }
        connections.removeAll()
        key = nil
        image = nil
        source = nil
        error = nil
    }

    func start(on preferred: String? = nil) {
        stop()
        addresses = QRSource.interfaceAddresses()
        guard let address = addresses.first(where: { $0 == preferred }) ?? addresses.first else {
            error = "未找到局域网地址。请连接 Wi-Fi 或以太网后重试。"
            return
        }
        host = address
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: .init(address), port: .any)
        guard let server = try? NWListener(using: params) else { fail(); return }
        listener = server
        server.stateUpdateHandler = { [weak self, weak server] state in
            MainActor.assumeIsolated {
                guard let self, let server, server === self.listener else { return }
                switch state {
                case .ready:
                    guard let port = server.port else { self.fail(); return }
                    self.display(port: port.rawValue)
                case .waiting, .failed: self.fail()
                default: break
                }
            }
        }
        server.newConnectionHandler = { [weak self, weak server] connection in
            MainActor.assumeIsolated {
                guard let self, let server, server === self.listener else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        server.start(queue: .main)
    }

    private func fail() {
        stop()
        error = "无法显示配对码。请检查本地网络权限，或返回使用设备地址。"
    }

    private func display(port: UInt16) {
        let sessionKey = SymmetricKey(size: .bits256)
        let token = sessionKey.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
        let qr = CIFilter.qrCodeGenerator()
        qr.message = Data("ypmconnect://tv1?host=\(host)&port=\(port)&key=\(token)".utf8)
        qr.correctionLevel = "M"
        guard let raw = qr.outputImage else { fail(); return }
        let pixels = raw.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let output = CIContext().createCGImage(pixels, from: pixels.extent) else { fail(); return }
        image = output
        key = sessionKey
        expires = .now + .seconds(120)
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            guard let self else { return }
            self.start(on: self.host)
        }
    }

    private func accept(_ connection: NWConnection) {
        guard connections.count < 4, key != nil, ContinuousClock.now < expires,
              case .hostPort(.ipv4(let ip), _) = connection.endpoint else {
            connection.cancel()
            return
        }
        let sender = ip.rawValue.map(String.init).joined(separator: ".")
        guard QRSource.isLAN(sender) else { connection.cancel(); return }
        connections.append(connection)
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak connection] in
            if let connection { self?.close(connection) }
        }
        // TCP can split either the two-byte length or the body over multiple packets.
        read(connection, count: 2) { [weak self] prefix in
            let length = Int(prefix.first!) * 256 + Int(prefix.last!)
            guard (29...4124).contains(length) else { self?.close(connection); return }
            self?.read(connection, count: length) { [weak self] body in
                guard let self, let key = self.key, ContinuousClock.now < self.expires,
                      let offer = QRSource(body, from: sender, key: key) else {
                    self?.close(connection)
                    return
                }
                // A receipt only acknowledges delivery. The user must still
                // approve the device before we open a pinned Connect session.
                self.connections.removeAll { $0 === connection }
                self.stop()
                self.source = offer
                connection.send(content: Data([1]), completion: .contentProcessed { _ in connection.cancel() })
                self.timer = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(90)) } catch { return }
                    self?.stop()
                    self?.error = "确认已超时，请重新扫码。"
                }
            }
        }
    }

    private func read(_ connection: NWConnection, count: Int, then: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, self.connections.contains(where: { $0 === connection }) else { return }
                guard error == nil, let data, data.count == count else { self.close(connection); return }
                then(data)
            }
        }
    }

    private func close(_ connection: NWConnection) {
        connections.removeAll { $0 === connection }
        connection.cancel()
    }
}
