// SPDX-License-Identifier: GPL-3.0-or-later
import CoreImage
import CryptoKit
import Foundation

/// Local integration test. Uses the real iPhone sender, a temporary listener
/// on this Mac's LAN interface and a synthetic invitation. No account or audio.
@main
struct QRTests {
    @MainActor static func main() async throws {
        let session = ConnectQR()
        defer { session.stop() }
        func scan() async throws -> TVPairing {
            session.start()
            for _ in 0..<50 where session.image == nil && session.error == nil {
                try await Task.sleep(for: .milliseconds(100))
            }
            guard let image = session.image else { throw ConnectFailure(session.error ?? "QR timeout") }
            let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil)
            let features = detector?.features(in: CIImage(cgImage: image))
            guard let result = features?.first as? CIQRCodeFeature, let raw = result.messageString,
                  let phone = TVPairing(raw), phone.host == session.host else {
                throw ConnectFailure("Unable to read TV QR")
            }
            return phone
        }
        let phone = try await scan()
        let invitation = "ypmconnect://v1?hosts=127.0.0.1%2C\(phone.host)&port=37421&fp="
            + String(repeating: "a", count: 64) + "&code=012345&id=phone&name=Test+iPhone"
        let key = SymmetricKey(size: .bits256)
        let data = try AES.GCM.seal(Data(invitation.utf8), using: key, authenticating: Data("SonaraTV/1".utf8)).combined!
        precondition(QRSource(data, from: phone.host, key: key) != nil)
        precondition(QRSource(data, from: "127.0.0.1", key: key) == nil)
        precondition(QRSource(data, from: "10.1.2.3" == phone.host ? "10.1.2.4" : "10.1.2.3", key: key) == nil)
        precondition(QRSource(data.dropLast(), from: phone.host, key: key) == nil)
        precondition(QRSource(data, from: phone.host, key: .init(size: .bits256)) == nil)
        do {
            try await phone.send(uri: "invalid")
            fatalError("Invalid link acknowledged")
        } catch { precondition(session.image != nil && session.source == nil) }
        try await phone.send(uri: invitation)
        precondition(session.image == nil && session.source?.name == "Test iPhone")
        precondition(session.source?.address.host == phone.host && session.source?.invitation.code == "012345")
        let fresh = try await scan()
        precondition(session.source == nil)
        do {
            try await phone.send(uri: invitation)
            fatalError("Expired invitation acknowledged")
        } catch { precondition(session.image != nil && session.source == nil) }
        try await fresh.send(uri: invitation)
        precondition(session.source != nil)
        session.stop()
        precondition(session.source == nil && session.image == nil)
        print("PASS QR round trip, sender binding, tampering, refresh, replay, stop")
    }
}
