// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import Foundation
import Network

/// A TV displays a single-use destination and a 256-bit invitation key. Only
/// the numeric address is presented on the phone. No DNS or URL loading.
struct TVPairing: Sendable {
    let host: String
    let port: UInt16
    private let key: SymmetricKey

    init?(_ raw: String) {
        let prefix = "ypmconnect://tv1?"
        guard raw.utf8.count <= 160, raw.hasPrefix(prefix) else { return nil }
        let fields = raw.dropFirst(prefix.count).split(separator: "&", omittingEmptySubsequences: false)
        guard fields.count == 3 else { return nil }
        var values: [Substring: Substring] = [:]
        for field in fields {
            let pair = field.split(separator: "=", omittingEmptySubsequences: false)
            guard pair.count == 2, values[pair[0]] == nil else { return nil }
            values[pair[0]] = pair[1]
        }
        guard let host = values["host"], Self.privateIPv4(host),
              let text = values["port"], let port = UInt16(text), port >= 1024, String(port) == text,
              let hex = values["key"], hex.utf8.count == 64,
              hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        var bytes = Data()
        var remainder = hex
        while !remainder.isEmpty {
            guard let byte = UInt8(remainder.prefix(2), radix: 16) else { return nil }
            bytes.append(byte)
            remainder = remainder.dropFirst(2)
        }
        self.host = String(host)
        self.port = port
        key = SymmetricKey(data: bytes)
    }

    private static func privateIPv4(_ host: Substring) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        let octets = parts.compactMap { UInt8($0) }
        guard octets.count == 4, octets.map(String.init).joined(separator: ".") == host else { return false }
        switch (octets[0], octets[1]) {
        case (10, _), (172, 16...31), (192, 168): return true
        default: return false
        }
    }

    func send(uri: String) async throws {
        try Task.checkCancellation()
        guard (1...4096).contains(uri.utf8.count), let address = IPv4Address(host),
              let endpoint = NWEndpoint.Port(rawValue: port) else { throw URLError(.badURL) }
        let box = try AES.GCM.seal(Data(uri.utf8), using: key, authenticating: Data("SonaraTV/1".utf8))
        guard let payload = box.combined else { throw URLError(.unknown) }
        let frame = Data([UInt8(payload.count >> 8), UInt8(payload.count & 255)]) + payload
        let connection = NWConnection(host: .ipv4(address), port: endpoint, using: .tcp)
        try await TVPairTransfer(connection).run(frame)
    }
}

/// Serialize completion, timeout and user cancellation, including cancellation
/// before the continuation is installed. Each attempt sends exactly one frame.
private final class TVPairTransfer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Sonara.tvPairing")
    private let connection: NWConnection
    private var reply: CheckedContinuation<Void, Error>?
    private var finished = false

    init(_ connection: NWConnection) { self.connection = connection }

    func run(_ frame: Data) async throws {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
                queue.async { [self] in
                    guard !finished else { reply.resume(throwing: CancellationError()); return }
                    self.reply = reply
                    queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                        self?.finish(.failure(URLError(.timedOut)))
                    }
                    connection.stateUpdateHandler = { [weak self] state in
                        if case .failed = state { self?.finish(.failure(URLError(.cannotConnectToHost))) }
                    }
                    connection.start(queue: queue)
                    connection.send(content: frame, completion: .contentProcessed { [weak self] error in
                        guard let self, !self.finished else { return }
                        guard error == nil else { self.finish(.failure(URLError(.networkConnectionLost))); return }
                        self.connection.receive(minimumIncompleteLength: 1, maximumLength: 1) {
                            [weak self] data, _, _, error in
                            guard error == nil, data == Data([1]) else {
                                self?.finish(.failure(URLError(.badServerResponse)))
                                return
                            }
                            self?.finish(.success(()))
                        }
                    })
                }
            }
        } onCancel: {
            self.queue.async { self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard !finished else { return }
        finished = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        reply?.resume(with: result)
        reply = nil
    }
}
