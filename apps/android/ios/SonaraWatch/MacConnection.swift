import CryptoKit
import Darwin
import Foundation
import Security

struct MacEndpoint: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let hosts: [String]
    let port: Int
    let fingerprint: String
    let token: String

    var valid: Bool {
        id.hasPrefix("peer:") && (6...133).contains(id.utf8.count)
            && id.dropFirst(5).utf8.allSatisfy { Self.labelByte($0) || $0 == 95 || $0 == 46 }
            && name.utf8.count <= 256 && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && name.rangeOfCharacter(from: .controlCharacters) == nil
            && (1...65535).contains(port) && (1...16).contains(hosts.count)
            && hosts.allSatisfy(Self.isLocalHost)
            && fingerprint.utf8.count == 64 && fingerprint.allSatisfy { $0.isASCII && $0.isHexDigit && !$0.isUppercase }
            && token.utf8.count == 64 && token.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    private static func labelByte(_ b: UInt8) -> Bool {
        (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b) || b == 45
    }

    static func isLocalHost(_ host: String) -> Bool {
        guard (1...253).contains(host.utf8.count), !host.utf8.contains(0) else { return false }
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            let ip = UInt32(bigEndian: ipv4.s_addr)
            return ip >> 24 == 10 || ip >> 20 == 0xac1 || ip >> 16 == 0xc0a8 || ip >> 16 == 0xa9fe
        }
        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, host, &ipv6) == 1 {
            return withUnsafeBytes(of: ipv6) { $0[0] & 0xfe == 0xfc || ($0[0] == 0xfe && $0[1] & 0xc0 == 0x80) }
        }
        guard host.lowercased().hasSuffix(".local") else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy {
            (1...63).contains($0.utf8.count) && $0.first != "-" && $0.last != "-" && $0.utf8.allSatisfy(labelByte)
        }
    }
}

// Each ephemeral session has exactly one pinned Mac. Do not fall back to
// system trust or forward an authenticated request to a redirect destination.
private final class MacTrust: NSObject, URLSessionTaskDelegate {
    let fingerprint: String
    init(_ fingerprint: String) { self.fingerprint = fingerprint }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        evaluate(challenge)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        evaluate(challenge)
    }

    private func evaluate(_ challenge: URLAuthenticationChallenge)
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.previousFailureCount == 0,
              challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return (.cancelAuthenticationChallenge, nil) }
        let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
        guard digest.map({ String(format: "%02x", $0) }).joined() == fingerprint else {
            return (.cancelAuthenticationChallenge, nil)
        }
        return (.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

@MainActor
final class MacConnection {
    let endpoint: MacEndpoint
    private let session: URLSession
    private let trust: MacTrust
    private var preferredHost: String?
    private nonisolated static let limit = 300 * 1024

    init(_ endpoint: MacEndpoint) {
        self.endpoint = endpoint
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.waitsForConnectivity = false
        config.allowsCellularAccess = false
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        config.httpMaximumConnectionsPerHost = 3
        trust = MacTrust(endpoint.fingerprint)
        session = URLSession(configuration: config, delegate: trust, delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func send(_ request: WatchRequest) async throws -> Data {
        guard endpoint.valid, request.valid, request.action == .state || request.target == endpoint.id
        else { throw URLError(.badURL) }
        let body = try JSONEncoder().encode(request)
        guard body.count <= Self.limit else { throw URLError(.dataLengthExceedsMaximum) }
        let readOnly: Bool
        switch request.action {
        case .state, .artwork, .albums, .albumTracks, .albumCover, .playlists, .tracks: readOnly = true
        default: readOnly = false
        }
        var seen = Set<String>()
        let hosts = ([preferredHost].compactMap { $0 } + endpoint.hosts).filter { seen.insert($0).inserted }
        let deadline = Date().addingTimeInterval(5)
        var failure = URLError(.cannotConnectToHost)
        // A lost reply to a control command does not mean it wasn't executed.
        for host in hosts.prefix(readOnly ? 3 : 1) {
            try Task.checkCancellation()
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { break }
            var url = URLComponents()
            url.scheme = "https"
            url.host = host.contains(":") ? "[\(host)]" : host
            url.port = endpoint.port
            url.path = "/watch/v1"
            guard let address = url.url else { throw URLError(.badURL) }
            var post = URLRequest(url: address, timeoutInterval: min(remaining, request.action == .state ? 2 : 3))
            post.httpMethod = "POST"
            post.httpBody = body
            post.setValue("application/json", forHTTPHeaderField: "Content-Type")
            post.setValue("Bearer " + endpoint.token, forHTTPHeaderField: "Authorization")
            do {
                let result = try await Self.response(session, post, trust)
                preferredHost = host
                return result
            } catch let error as URLError {
                try Task.checkCancellation()
                switch error.code {
                case .badServerResponse, .userAuthenticationRequired, .dataLengthExceedsMaximum: throw error
                default: failure = error
                }
            }
        }
        throw failure
    }

    private nonisolated static func response(_ session: URLSession, _ post: URLRequest, _ trust: MacTrust) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: post, delegate: trust)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        guard response.expectedContentLength <= limit else {
            bytes.task.cancel()
            throw URLError(.dataLengthExceedsMaximum)
        }
        var result = Data()
        for try await byte in bytes {
            guard result.count < limit else {
                bytes.task.cancel()
                throw URLError(.dataLengthExceedsMaximum)
            }
            result.append(byte)
        }
        return result
    }

    private static var key: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "Sonara.MacConnection.v1",
         kSecAttrAccount: "endpoints", kSecAttrSynchronizable: false]
    }

    private static func valid(_ endpoints: [MacEndpoint]) -> Bool {
        endpoints.count <= 32 && endpoints.allSatisfy(\.valid) && Set(endpoints.map(\.id)).count == endpoints.count
    }

    static func load() -> [MacEndpoint] {
        var query = key
        query[kSecReturnData] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, data.count <= limit,
              let endpoints = try? JSONDecoder().decode([MacEndpoint].self, from: data),
              valid(endpoints) else { return [] }
        return endpoints
    }

    static func save(_ endpoints: [MacEndpoint]) throws {
        guard valid(endpoints) else { throw CocoaError(.coderInvalidValue) }
        let query = key
        var status: OSStatus
        if endpoints.isEmpty {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        } else {
            let values: [CFString: Any] = [kSecValueData: try JSONEncoder().encode(endpoints),
                                          kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
            status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(query.merging(values) { _, value in value } as CFDictionary, nil)
            }
        }
        guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
    }
}
