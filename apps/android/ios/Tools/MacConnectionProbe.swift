import Foundation

enum ProbeFailure: Error { case unexpected(String) }

@main struct Probe {
  @MainActor static func main() async {
    do { try await test() } catch let e as URLError {
      print("FAIL transport", e.errorCode)
      exit(1)
    } catch let ProbeFailure.unexpected(why) {
      print("FAIL check", why)
      exit(1)
    } catch {
      print("FAIL unexpected error", String(describing: type(of: error)))
      exit(1)
    }
  }
  @MainActor static func test() async throws {
    let config = try Data(contentsOf: URL(fileURLWithPath: "test.json"))
    let endpoint = try JSONDecoder().decode(MacEndpoint.self, from: config)
    let valid = MacConnection(endpoint)
    let id = endpoint.id
    guard endpoint.valid, !MacEndpoint.isLocalHost("127.0.0.1"),
      !MacEndpoint.isLocalHost("8.8.8.8"),
      !MacEndpoint.isLocalHost("host.local/escape"), !MacEndpoint.isLocalHost("10.0.0.1:1234"),
      MacEndpoint.isLocalHost("10.0.0.2"), MacEndpoint.isLocalHost("host.local")
    else {
      throw ProbeFailure.unexpected("host rules")
    }
    let forged = MacEndpoint(
      id: id, name: "fake", hosts: endpoint.hosts, port: endpoint.port,
      fingerprint: String(repeating: "0", count: 64), token: endpoint.token)
    let revoked = MacEndpoint(
      id: id, name: "fake", hosts: endpoint.hosts, port: endpoint.port,
      fingerprint: endpoint.fingerprint, token: String(repeating: "0", count: 64))
    func rejected(
      _ name: String, _ conn: MacConnection, _ request: WatchRequest, code: URLError.Code? = nil
    ) async throws {
      do {
        _ = try await conn.send(request)
        throw ProbeFailure.unexpected(name)
      } catch let error as URLError {
        if let code, error.code != code {
          throw ProbeFailure.unexpected(name + " status " + String(error.errorCode))
        }
        print("PASS", name, "rejected", error.errorCode)
      }
    }
    try await rejected("mismatched DER pin", MacConnection(forged), .init(action: .state))
    let response = try await valid.send(.init(action: .state))
    let snap = try JSONDecoder().decode(WatchSnapshot.self, from: response)
    guard snap.players.first?.id == id, snap.players.first?.title == "Synthetic" else {
      throw ProbeFailure.unexpected("state")
    }
    print("PASS self-signed pin and JSON state")
    try await rejected(
      "wrong bearer", MacConnection(revoked), .init(action: .state), code: .badServerResponse)
    let data = try await valid.send(.init(action: .playlists, target: id, offset: 0))
    let page = try JSONDecoder().decode(WatchLibraryPage.self, from: data)
    guard page.items.count == 1, page.items[0].title == "Fixture" else {
      throw ProbeFailure.unexpected("playlists")
    }
    print("PASS playlist round trip")
    let bytes = try await valid.send(
      .init(action: .seek, target: id, trackID: "song1", value: 31.5))
    let sought = try JSONDecoder().decode(WatchSnapshot.self, from: bytes)
    guard sought.players.first?.position == 31.5 else { throw ProbeFailure.unexpected("seek") }
    print("PASS authenticated playback control")
    try await rejected(
      "wrong device", valid, .init(action: .play, target: "peer:wrong", trackID: "song1"),
      code: .badURL)
    try await rejected(
      "invalid seek", valid, .init(action: .seek, target: id, trackID: "song1", value: -1),
      code: .badURL)
    try await rejected(
      "oversized body", valid,
      .init(action: .play, target: id, trackID: String(repeating: "x", count: 300 * 1024)),
      code: .dataLengthExceedsMaximum)
    try await rejected(
      "HTTP 307", valid, .init(action: .albums, target: id), code: .badServerResponse)
    try await rejected(
      "oversized declared response", valid, .init(action: .tracks, target: id, playlistID: "one"),
      code: .dataLengthExceedsMaximum)
    try await rejected(
      "oversized chunked response", valid,
      .init(action: .albumTracks, target: id, playlistID: "one"), code: .dataLengthExceedsMaximum)
    try await rejected(
      "control with dropped reply", valid, .init(action: .next, target: id, trackID: "song1"))
  }
}
