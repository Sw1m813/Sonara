// SPDX-License-Identifier: GPL-3.0-or-later
// Read only the disposable simulator named on the command line. Never log the QR payload.
import Foundation
import CoreImage

@main
struct ScanSender {
    static func main() async throws {
        let simulator = CommandLine.arguments[1]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let screenshot = directory.appendingPathComponent("screen.png")
        defer { try? FileManager.default.removeItem(at: directory) }
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil)
        for _ in 0..<45 {
            try await Task.sleep(for: .seconds(1))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
            capture.arguments = ["simctl", "io", simulator, "screenshot", "--type=png", screenshot.path]
            capture.standardOutput = FileHandle.nullDevice
            capture.standardError = FileHandle.nullDevice
            try capture.run()
            capture.waitUntilExit()
            guard capture.terminationStatus == 0 else { continue }
            let image = CIImage(data: try Data(contentsOf: screenshot))
            try FileManager.default.removeItem(at: screenshot)
            guard let image, let codes = detector?.features(in: image),
                  let feature = codes.first as? CIQRCodeFeature, let raw = feature.messageString,
                  let phone = TVPairing(raw), QRSource.interfaceAddresses().contains(phone.host) else { continue }
            let fixture = Process()
            fixture.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            fixture.arguments = ["dart", "--disable-dart-dev", "--packages=packages/ypm_extensions_core/.dart_tool/package_config.json",
                                 "apps/tvos/Tests/ScanFixture.dart", phone.host]
            let pipe = Pipe()
            fixture.standardOutput = pipe
            try fixture.run()
            defer { if fixture.isRunning { fixture.terminate() } }
            let bytes = pipe.fileHandleForReading.availableData
            guard let invitation = String(data: bytes, encoding: .utf8)?.split(separator: "\n").first,
                  (try? ConnectInvitation(link: String(invitation))) != nil else { throw ConnectFailure("Fixture failed") }
            try await phone.send(uri: String(invitation))
            print("Received QR acknowledgement")
            fixture.waitUntilExit()
            guard fixture.terminationStatus == 0 else { throw ConnectFailure("Pairing failed") }
            print("PASS authenticated phone session")
            return
        }
        throw ConnectFailure("Simulator QR unavailable")
    }
}
