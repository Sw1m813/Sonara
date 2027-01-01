// SPDX-License-Identifier: GPL-3.0-or-later
import Combine
import Darwin
import Foundation
#if os(tvOS)
import UIKit
#endif

/// Passive IPv4 broadcast discovery while the add-device screen is visible.
/// A restricted network or an unavailable port leaves manual pairing available.
@MainActor
final class ConnectDiscovery: ObservableObject {
    @Published private(set) var sources: [NearbySource] = []
    private var lastSeen: [String: TimeInterval] = [:]
    private var reader: Task<Void, Never>?
    private var fd: Int32 = -1

    var invite: ((Data,String) -> Void)?

    func start() {
        guard fd < 0 else { return }
        #if os(tvOS)
        guard invite != nil || UIApplication.shared.applicationState == .active else { return }
        #endif
        let socket = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socket >= 0 else { return }
        var yes: Int32 = 1
        let size = socklen_t(MemoryLayout<Int32>.size)
        var local = sockaddr_in()
        local.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = UInt16(invite == nil ? 37422 : 37423).bigEndian
        let length = socklen_t(local.sin_len)
        guard setsockopt(socket, SOL_SOCKET, SO_REUSEADDR, &yes, size) == 0,
              setsockopt(socket, SOL_SOCKET, SO_REUSEPORT, &yes, size) == 0,
              withUnsafePointer(to: &local, { ptr in
                  ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                      Darwin.bind(socket, $0, length)
                  }
              }) == 0 else {
            Darwin.close(socket)
            return
        }
        fd = socket
        reader = Task { [weak self] in
            while !Task.isCancelled {
                self?.poll()
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    func stop() {
        reader?.cancel()
        reader = nil
        if fd >= 0 { Darwin.close(fd); fd = -1 }
        lastSeen.removeAll()
        if !sources.isEmpty { sources.removeAll() }
    }

    deinit {
        reader?.cancel()
        if fd >= 0 { Darwin.close(fd) }
    }

    private func poll() {
        #if os(tvOS)
        guard invite != nil || UIApplication.shared.applicationState == .active else { stop(); return }
        #endif
        let now = ProcessInfo.processInfo.systemUptime
        // Low-power senders advertise every 25 seconds. Allow one missed beacon.
        lastSeen = lastSeen.filter { now - $0.value < 60 }
        var next = sources.filter { lastSeen[$0.id] != nil }
        let capacity = NearbySource.packetLimit + 1
        var bytes = [UInt8](repeating: 0, count: capacity)
        // Bound both parsing work and UI updates even on a busy broadcast LAN.
        for _ in 0..<16 {
            var sender = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &bytes, capacity, MSG_DONTWAIT, $0, &length)
                }
            }
            if count < 0 { break }
            var ip = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard count > 0, count < capacity, sender.sin_family == AF_INET,
                  inet_ntop(AF_INET, &sender.sin_addr, &ip, socklen_t(INET_ADDRSTRLEN)) != nil
            else { continue }
            let packet = Data(bytes.prefix(count))
            if let invite {
                invite(packet, String(cString:ip))
                continue
            }
            guard let source = NearbySource.parse(packet, sender: String(cString: ip))
            else { continue }
            if let existing = next.first(where: { $0.id == source.id }) {
                guard existing == source else { continue }
            } else {
                guard next.count < 24 else { continue }
                next.append(source)
            }
            lastSeen[source.id] = now
        }
        if next != sources { sources = next }
    }
}
